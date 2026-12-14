# frozen_string_literal: true

# Trial Balance for a ledger-style model.
#
# Every ledger line that names an account posts a matching Payment against it
# (see the model's #modify_account_balance). This report re-checks that
# invariant over a filtered set of rows and groups the ones that break it, so
# the figures on the ledger and the figures on the account can be reconciled.
#
#   report = TrialBalanceReport.new(LedgerBook, scope: rows, params: params, per_page: 25)
#   report.buckets                  # => [Bucket(key: :mismatch, ...), ...]
#   report.payment_debit_for(row)   # => 1500.0
#
# The buckets are lazy: nothing is queried until #buckets is called, so an
# index page can build the report and pay for it only when the tab is open.
class TrialBalanceReport
  # Query-level facts about each supported model. Wording lives in the views.
  MODELS = {
    'LedgerBook' => {
      param_prefix: 'lb',
      payment_association: :payments,
      party_association: :sys_user,
      party_table: 'sys_users',
      party_label: 'Party',
      includes: %i[sys_user account]
    },
    'StaffLedgerBook' => {
      param_prefix: 'slb',
      payment_association: :payment,
      party_association: :staff,
      party_table: 'staffs',
      party_label: 'Staff',
      includes: %i[staff account]
    }
  }.freeze

  PAYMENT_DEBIT_SQL   = 'ROUND(COALESCE(SUM(payments.debit), 0), 2)'
  PAYMENT_CREDIT_SQL  = 'ROUND(COALESCE(SUM(payments.credit), 0), 2)'
  MISSING_PAYMENT_SQL = 'COUNT(payments.id) = 0'

  # The tabs, in the order they are shown. The first one is what opens by
  # default, so it is the widest net.
  BUCKETS = [
    { key: :mismatch,
      label: 'Mismatch',
      hint: 'Any line whose account payment is missing or does not match' },
    { key: :debit_mismatch,
      label: 'Debit Mismatch',
      hint: 'Ledger debit does not equal the linked payment debit' },
    { key: :credit_mismatch,
      label: 'Credit Mismatch',
      hint: 'Ledger credit does not equal the linked payment credit' },
    { key: :missing_payment,
      label: 'No Payment',
      hint: 'Line names an account but posted no payment against it' },
    { key: :missing_account,
      label: 'No Account',
      hint: 'Hand-entered line that never named an account, so it could not post' },
    { key: :missing_party,
      label: 'No %{party}',
      hint: 'Line has no %{party} attached, or the %{party} has been deleted' }
  ].freeze

  # One tab of the report: what it is called, how many rows match in total, and
  # the page of rows currently being looked at.
  Bucket = Struct.new(:key, :label, :hint, :entries, :total, :totals, :page_param,
                      keyword_init: true)

  attr_reader :model

  # +scope+ is the already-filtered set of rows to judge (date range, party,
  # account); the report narrows it further per bucket.
  def initialize(model, scope:, params:, per_page: 25)
    @model    = model
    @config   = MODELS.fetch(model.name)
    @params   = params
    @per_page = per_page
    # Ordering and eager loads belong to the caller's own listing; as a
    # sub-select they only get in the way.
    @scope = scope.unscope(:includes, :order, :limit, :offset).balance_affecting
  end

  def buckets
    @buckets ||= BUCKETS.map { |definition| build_bucket(definition) }
  end

  def party_label
    @config[:party_label]
  end

  def party_association
    @config[:party_association]
  end

  # Page parameters this report owns, so a link can reset the others while
  # paging through one bucket.
  def page_params
    buckets.map(&:page_param)
  end

  # The payment accessors below only cover rows that appear in a bucket -- those
  # are the only ones ever rendered, and the payments behind them are fetched in
  # one pass. A row that is in no bucket reads back as having no payment.
  def payment_ids_for(row)
    payment_index.dig(row.id, :ids) || []
  end

  def payment?(row)
    payment_ids_for(row).any?
  end

  def payment_debit_for(row)
    payment_index.dig(row.id, :debit).to_f
  end

  def payment_credit_for(row)
    payment_index.dig(row.id, :credit).to_f
  end

  # Plain-language reasons this row is in a bucket, for the "Issue" column.
  def issues_for(row)
    issues = []
    issues << "#{party_label} missing" if row.public_send(party_association).blank?
    issues << 'Account missing' if row.account_id.blank? && row.expects_account?
    return issues unless row.posts_own_account_payment?

    if payment?(row)
      issues << 'Debit mismatch'  if row.debit.to_f.round(2) != payment_debit_for(row).round(2)
      issues << 'Credit mismatch' if row.credit.to_f.round(2) != payment_credit_for(row).round(2)
    else
      issues << 'Payment missing'
    end
    issues
  end

  private

  def table
    @table ||= @model.table_name
  end

  def build_bucket(definition)
    page_param = "#{@config[:param_prefix]}_#{definition[:key]}_page"
    matching   = @model.where(id: ids_for(definition[:key]))
    entries    = matching.includes(@config[:includes])
                         .order(id: :desc)
                         .page(@params[page_param])
                         .per(@per_page)

    Bucket.new(
      key: definition[:key],
      label: format(definition[:label], party: party_label),
      hint: format(definition[:hint], party: party_label.downcase),
      entries: entries,
      total: matching.count,
      totals: {
        credit: entries.sum { |row| row.credit.to_f },
        debit: entries.sum { |row| row.debit.to_f }
      },
      page_param: page_param
    )
  end

  # Each bucket is expressed as a sub-select of ids so the listing itself can
  # stay a plain, eager-loadable relation.
  def ids_for(key)
    case key
    when :mismatch        then grouped_ids("(#{MISSING_PAYMENT_SQL}) OR (#{debit_mismatch_sql}) OR (#{credit_mismatch_sql})")
    when :debit_mismatch  then grouped_ids(debit_mismatch_sql)
    when :credit_mismatch then grouped_ids(credit_mismatch_sql)
    when :missing_payment then grouped_ids(MISSING_PAYMENT_SQL)
    when :missing_account then @scope.missing_account.select("#{table}.id")
    when :missing_party   then missing_party_ids
    end
  end

  # Only lines that are supposed to post their own payment can be judged
  # against one; document-backed lines are posted by the document.
  def grouped_ids(having_sql)
    @scope.posts_own_account_payment
          .left_joins(@config[:payment_association])
          .group("#{table}.id")
          .having(Arel.sql(having_sql))
          .select("#{table}.id")
  end

  # A LEFT JOIN catches both a NULL foreign key and one pointing at a party
  # that has since been deleted.
  def missing_party_ids
    @scope.left_joins(party_association)
          .where(@config[:party_table] => { id: nil })
          .select("#{table}.id")
  end

  def entry_debit_sql
    "ROUND(COALESCE(MAX(#{table}.debit), 0), 2)"
  end

  def entry_credit_sql
    "ROUND(COALESCE(MAX(#{table}.credit), 0), 2)"
  end

  def debit_mismatch_sql
    "COUNT(payments.id) > 0 AND #{entry_debit_sql} <> #{PAYMENT_DEBIT_SQL}"
  end

  def credit_mismatch_sql
    "COUNT(payments.id) > 0 AND #{entry_credit_sql} <> #{PAYMENT_CREDIT_SQL}"
  end

  # One pass over the payments behind every row on show, rather than one query
  # per row.
  def payment_index
    @payment_index ||= begin
      ids = buckets.flat_map { |bucket| bucket.entries.map(&:id) }.uniq
      Payment.where(paymentable_type: @model.name, paymentable_id: ids)
             .order(:id)
             .pluck(:paymentable_id, :id, :debit, :credit)
             .group_by(&:first)
             .transform_values do |rows|
               { ids: rows.map { |row| row[1] },
                 debit: rows.sum { |row| row[2].to_f },
                 credit: rows.sum { |row| row[3].to_f } }
             end
    end
  end
end
