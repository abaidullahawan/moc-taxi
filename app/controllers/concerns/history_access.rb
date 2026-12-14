# frozen_string_literal: true

# How far back the signed-in user may see sales, purchases, their returns,
# damage / settlements and orders (HistoryLimits, set by the company's super
# admin). Copied into Current for the models:
#
#   history_floor       the earliest time the user may see, every request
#                       (nil = everything); HistoryDated checks records and
#                       voucher dates against it
#   read_history_floor  the same, only for the length of a GET of a page that
#                       reads within it (reads_within_history): every
#                       document model then reads from it (HistoryReadScope)
#
# Developers, super admins and system operators have no limit, nor does anyone
# while the super admin has set none: every page stays as it was.
module HistoryAccess
  extend ActiveSupport::Concern

  # Raised by #check_history! deep in an action (a form opened from an older
  # document); answered as #refuse_history_access.
  class Refused < StandardError; end

  class_methods do
    # The read-only pages that list or add documents up (voucher lists,
    # reports, dashboards): on a GET they read only the user's history.
    def reads_within_history(**options)
      around_action :read_within_history, **options, if: -> { request.get? || request.head? }
    end
  end

  # Runs the block reading every document, on a page that reads within the
  # user's history: stock and serial reconciliation, which must see it all.
  def self.everything
    floor = Current.read_history_floor
    Current.read_history_floor = nil
    yield
  ensure
    Current.read_history_floor = floor
  end

  included do
    before_action :set_history_floor
    rescue_from HistoryAccess::Refused, with: :refuse_history_access
    helper_method :history_floor, :history_floor_label, :history_read_applied?
  end

  private

  # The earliest time the user may see (nil = everything).
  def history_floor
    Current.history_floor
  end

  def history_floor_label
    history_floor&.to_date&.strftime('%-d %b %Y')
  end

  # Whether this page's documents were cut at the user's floor (the notice
  # under the page header).
  def history_read_applied?
    Current.read_history_floor.present? || @history_floor_applied.present?
  end

  def set_history_floor
    Current.history_floor = Current.read_history_floor = nil
    return unless current_user && !HistoryLimits.exempt?(current_user)

    Current.history_floor = HistoryLimits.for(@pos_setting).floor_for(current_user)
  end

  def read_within_history
    Current.read_history_floor = Current.history_floor
    yield
  ensure
    Current.read_history_floor = nil
  end

  # before_action, after the record is loaded: a document dated before the
  # user's floor is refused -- and on the ledgers, an entry or payment saved
  # before it (their rows before the floor are not listed either).
  def ensure_history_access
    record = @model_object || @order
    return if record.nil? || history_visible?(record)

    refuse_history_access
  end

  # Ledger rows held back before the floor (the ledgers and account
  # statements list them from it); other records have no limit.
  HISTORY_ROW_MODELS = %w[LedgerBook Payment].freeze

  def history_visible?(record)
    return record.within_history? if record.respond_to?(:within_history?)
    return true unless HISTORY_ROW_MODELS.include?(record.class.base_class.name)

    floor = history_floor
    date = record.respond_to?(:created_at_in_database) ? (record.created_at_in_database || record.created_at) : nil
    floor.nil? || date.nil? || date >= floor
  end

  # A document an action reads from -- the voucher a new form copies or
  # returns (?duplicate=&id=, ?return_id=, ?source_id=, ?order_id=) -- dated
  # before the user's floor stops the action (Refused).
  def check_history!(record)
    return record if record.nil? || !record.respond_to?(:within_history?) || record.within_history?

    raise Refused
  end

  # The activity log a limited user sees: changes made from their floor on,
  # and of the documents HistoryLimits covers, only those dated from it.
  def within_history_logs(versions)
    floor = history_floor
    return versions if floor.nil?

    versions = within_history_rows(versions)
    table = versions.arel_table
    conditions = HistoryLimits::DOCUMENT_MODELS.filter_map do |name|
      model = name.safe_constantize
      next unless model.respond_to?(:history_since) && model.table_exists?

      table[:item_type].eq(name).and(table[:item_id].in(model.unscoped.history_since(floor).select(:id).arel))
    end
    others = table[:item_type].not_in(HistoryLimits::DOCUMENT_MODELS).or(table[:item_type].eq(nil))
    versions.where(conditions.reduce(others) { |all, condition| all.or(condition) })
  end

  # PaperTrail versions of +model_name+ documents, only those of documents
  # the user may see (their date, deleted ones included).
  def within_history_versions(versions, model_name)
    floor = history_floor
    model = model_name.to_s.safe_constantize
    return versions if floor.nil? || model.nil? || !model.include?(HistoryDated)

    versions.where(item_id: model.unscoped.where(model.arel_table[:created_at].gteq(floor)).select(:id))
  end

  # +scope+'s rows dated from the user's floor (ledger entries, payments,
  # stock logs: tables the document scope does not cover). Marks the page for
  # the notice.
  def within_history_rows(scope, column = :created_at)
    floor = history_floor
    return scope if floor.nil?

    @history_floor_applied = true
    scope.where(scope.arel_table[column].gteq(floor))
  end

  # A from-date (string, date or time; blank = none) raised to the user's
  # floor: the floor when it is earlier or blank, as it was otherwise.
  def history_from(date)
    floor = history_floor
    return date if floor.nil?

    parsed = date.presence && (date.respond_to?(:to_time) ? date.to_time : Time.zone.parse(date.to_s))
    parsed && parsed >= floor ? date : floor
  rescue ArgumentError
    floor
  end

  # +range+ starting no earlier than the floor being read: for counts over
  # tables the scope does not cover (serial_numbers). A range wholly before
  # the floor becomes an empty one at the floor.
  def history_range(range)
    floor = Current.read_history_floor
    return range if floor.nil? || range.begin.nil? || range.begin >= floor

    range.end.nil? || range.end >= floor ? (floor..range.end) : (floor...floor)
  end

  def history_refusal_message
    "That is older than the history you can see (from #{history_floor_label})."
  end

  def refuse_history_access
    message = history_refusal_message
    respond_to do |format|
      format.html { redirect_back fallback_location: dashboard_path, alert: message }
      format.js { render js: "alert(#{message.to_json});", status: :forbidden }
      format.json { render json: { error: message }, status: :forbidden }
      format.any { head :forbidden }
    end
  end
end
