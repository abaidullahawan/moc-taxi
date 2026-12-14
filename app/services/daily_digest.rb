# End-of-day summary for one tenant: new leads, sales, purchases, returns and
# expenses recorded on `date`. Emailed to the tenant's owner by DigestMailer
# from `rake digest:daily`.
#
# Reads whatever tenant ActiveRecord is connected to -- the caller is expected
# to have called establish_connection for `tenant` first.
class DailyDigest
  # previous_* are the same figures for the day before, for the "vs previous
  # day" line; key picks the tile's accent colour in the template.
  Row = Struct.new(:key, :label, :count, :amount, :previous_count, :previous_amount, keyword_init: true)

  attr_reader :tenant, :date

  def initialize(tenant, date = Time.zone.today)
    @tenant = tenant
    @date = date
  end

  def pos_setting
    @pos_setting ||= PosSetting.last
  end

  def company_name
    pos_setting&.display_name.presence || pos_setting&.name.presence || tenant.to_s.titleize
  end

  # Only the addresses typed into Email To / CC / BCC on the user form, from
  # every user whose company is this tenant, merged into one email. No
  # fallback: a company whose users left those fields blank gets nothing.
  #
  # company_type, not company_list: company_list is every tenant a user may
  # switch to (a developer's spans all of them), so it would send one person
  # every company's figures.
  def recipients
    @recipients ||= begin
      users = User.where(company_type: tenant).to_a
      to = users.flat_map { |user| split_emails(user.email_to) }.uniq(&:downcase)
      cc = users.flat_map { |user| split_emails(user.email_cc) }.uniq(&:downcase)
      bcc = users.flat_map { |user| split_emails(user.email_bcc) }.uniq(&:downcase)
      cc -= to
      bcc -= to + cc
      { to: to, cc: cc, bcc: bcc }
    end
  end

  def recipients?
    recipients.values.any?(&:present?)
  end

  # Only rows for modules this tenant has ever used, so a POS shop isn't told
  # "New leads: 0" every night and a Dealer isn't shown empty purchases.
  def rows
    @rows ||= begin
      previous = rows_for((date - 1).all_day).index_by(&:key)
      rows_for(date.all_day).each do |row|
        row.previous_count = previous[row.key]&.count
        row.previous_amount = previous[row.key]&.amount
      end
    end
  end

  def activity?
    rows.any? { |row| row.count.positive? }
  end

  # Every record behind the day's totals, oldest first, for the PDF report:
  # { sales: [Sale, ...], leads: [Lead, ...], ... }
  def records
    @records ||= sources.to_h do |key, source|
      day = source[:scopes].flat_map do |scope|
        scope.where(created_at: date.all_day).preload(PRELOADS.fetch(scope.klass.name, [])).to_a
      end
      [key, day.sort_by(&:created_at)]
    end
  end

  # SQL SUM of `column` over the day's records for `key`. Totals must come from
  # here, not from adding up `records`: MySQL hands float columns to Ruby
  # rounded to 6 significant digits, while SUM() uses the stored value, so the
  # two drift by a rupee (56,091 vs 56,090) and Balance went to -1.
  def day_sum(key, column)
    sources.fetch(key)[:scopes].sum { |scope| scope.where(created_at: date.all_day).sum(column).to_f }
  end

  private

  VOUCHERS = {
    sales: ['Sales', 'Sale'],
    sale_returns: ['Sale returns', 'SaleReturn'],
    purchases: ['Purchases', 'Purchase'],
    purchase_returns: ['Purchase returns', 'PurchaseReturn']
  }.freeze

  PRELOADS = {
    'Lead' => %i[contact lead_source lead_status assigned_user],
    'Sale' => %i[sys_user account],
    'SaleReturn' => %i[sys_user account],
    'Purchase' => %i[sys_user account],
    'PurchaseReturn' => %i[sys_user account],
    'ExpenseEntry' => %i[expense_type account]
  }.freeze

  # key => { label:, scopes: [base relations], amount: column or nil }, only for
  # modules this tenant has ever used.
  def sources
    @sources ||= begin
      list = {}
      list[:leads] = { label: 'New leads', scopes: [Lead.all], amount: nil } if table?('leads')
      # Each kind's invoices, from the table they live in.
      VOUCHERS.each do |key, (label, kind)|
        scopes = VoucherQuery.headers(kind).select { |scope| table?(scope.table_name) }
        list[key] = { label: label, scopes: scopes, amount: :total_bill } if scopes.any?
      end
      # ExpenseEntry isn't acts_as_paranoid but does soft-delete via deleted_at.
      list[:expenses] = { label: 'Expenses', scopes: [ExpenseEntry.where(deleted_at: nil)], amount: :amount } if table?('expense_entries')
      list.select { |key, source| ever_used?(key, source[:scopes]) }
    end
  end

  def ever_used?(key, scopes)
    scopes.any?(&:exists?)
  rescue ActiveRecord::StatementInvalid => e
    # A tenant that missed a migration (see migrations run per tenant DB) loses
    # this row, not the whole email.
    Rails.logger.warn("[DailyDigest] #{tenant} #{key}: #{e.message}")
    false
  end

  def rows_for(range)
    sources.map do |key, source|
      day = source[:scopes].map { |scope| scope.where(created_at: range) }
      amount = day.sum { |scope| scope.sum(source[:amount]).to_f } if source[:amount]
      Row.new(key: key, label: source[:label], count: day.sum(&:count), amount: amount)
    end
  end

  def table?(name)
    ActiveRecord::Base.connection.data_source_exists?(name)
  end

  def split_emails(value)
    value.to_s.split(/[,;\s]+/).map(&:strip).select { |email| email.include?('@') }
  end
end
