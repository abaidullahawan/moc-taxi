# frozen_string_literal: true

# Sales / purchase history limit (HistoryLimits): on the pages that read
# within it (HistoryAccess.reads_within_history -- voucher lists, reports,
# dashboards, summaries), a limited user sees only documents dated from their
# floor. As BranchReadScope does for branches, the document models read only
# from Current.read_history_floor while it is set -- for the length of such a
# GET, never while anything is saved -- so stock, serials, return limits and
# balances always see every document.
#
# A header's created_at is its Voucher date. A line keeps the time it was
# saved, so it goes by its header's date (ReportsController#bills_dated_in):
# SaleItem by its Sale, SaleOrderItem by its SaleOrder, and so on.
module HistoryReadScope
  extend ActiveSupport::Concern

  included do
    default_scope do
      floor = Current.read_history_floor
      floor ? history_since(floor) : all
    end
  end

  class_methods do
    # Documents dated from +floor+ (nil = all): headers by their own date,
    # lines by their header's.
    def history_since(floor)
      return all if floor.nil?

      header = history_header_class
      return where(arel_table[:created_at].gteq(floor)) if header.nil?

      key = "#{header.name.underscore}_id"
      return all unless column_names.include?(key)

      where(key => header.unscoped.where(header.arel_table[:created_at].gteq(floor)).select(:id))
    end

    # The documents the signed-in user may see (Current.history_floor), for
    # lists built outside a read-within-history page (pickers, lookups).
    def within_history(floor = Current.history_floor)
      history_since(floor)
    end

    # A line model's header (SaleItem -> Sale); nil for a header.
    def history_header_class
      return @history_header_class if defined?(@history_header_class)

      @history_header_class = name.end_with?('Item') ? name.delete_suffix('Item').safe_constantize : nil
    end
  end
end
