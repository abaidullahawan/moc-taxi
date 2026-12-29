# frozen_string_literal: true

# Rows that can belong to one voucher (ledger_books, salary_details,
# product_warranties): through the legacy purchase_sale_detail_id, or, since
# the voucher split, through the split table's own key. A legacy voucher's rows
# carry both once VoucherSplit::Backfill has run; a split voucher's rows carry
# only theirs.
#
# Tenant schemas differ, so the keys are read from the connection's schema
# cache (per tenant database) rather than from the model's column list.
module VoucherLinked
  extend ActiveSupport::Concern

  # key => association, in the order #voucher looks.
  VOUCHER_KEYS = {
    'sale_id' => :sale, 'purchase_id' => :purchase, 'sale_return_id' => :sale_return,
    'purchase_return_id' => :purchase_return, 'settlement_id' => :settlement,
    'serial_adjustment_id' => :serial_adjustment
  }.freeze

  class_methods do
    # The voucher keys this tenant's table has, the legacy one included.
    def voucher_keys
      present = connection.schema_cache.columns_hash(table_name).keys
      (['purchase_sale_detail_id'] + VOUCHER_KEYS.keys) & present
    end

    # Rows that belong to no voucher, legacy or split.
    def outside_vouchers
      where(voucher_keys.index_with(nil))
    end

    # Ledger list PDF: rows that only name purchase_sale_detail_id resolve the
    # split copy per row (#legacy_voucher_copy). Warm the thread cache here so
    # export does a handful of queries, not four per row.
    def preload_legacy_vouchers_for_export!(scope)
      return unless connection.schema_cache.columns_hash(table_name).key?('purchase_sale_detail_id')

      rel = scope.is_a?(ActiveRecord::Relation) ? scope : where(id: Array(scope).map(&:id))
      rel = rel.where.not(purchase_sale_detail_id: nil)
      split_keys = voucher_keys - ['purchase_sale_detail_id']
      if split_keys.any?
        null_checks = split_keys.map { |col| "#{table_name}.#{col} IS NULL" }.join(' AND ')
        rel = rel.where(null_checks)
      end
      psd_ids = rel.reorder(nil).distinct.pluck(:purchase_sale_detail_id)
      VoucherQuery.preload_legacy_copies(psd_ids, into: legacy_voucher_cache)
    end

    def legacy_voucher_cache
      Thread.current[:"#{table_name}_legacy_voucher_cache"] ||= {}
    end
  end

  # The split voucher this row belongs to, nil for none. A legacy row that
  # names its voucher only by purchase_sale_detail_id (VoucherSplit::Backfill
  # gives the split key to a voucher's own ledger row alone, not to the rent
  # or labour rows raised against it) is found through the copy's
  # legacy_psd_id.
  def voucher
    return @voucher if defined?(@voucher)

    @voucher = linked_voucher || legacy_voucher_copy
  end

  # True for a row raised against a voucher, also one that no longer exists.
  def voucher_linked?
    self.class.voucher_keys.any? { |key| self[key].present? }
  end

  private

  def linked_voucher
    VOUCHER_KEYS.each do |key, association|
      next unless has_attribute?(key) && self[key].present? && self.class.reflect_on_association(association)

      record = public_send(association)
      return record if record
    end
    nil
  end

  def legacy_voucher_copy
    return unless has_attribute?('purchase_sale_detail_id') && purchase_sale_detail_id.present?

    cache = self.class.legacy_voucher_cache
    id = purchase_sale_detail_id
    return cache[id] if cache.key?(id)

    cache[id] = VoucherQuery.copy_of(id)
  end
end
