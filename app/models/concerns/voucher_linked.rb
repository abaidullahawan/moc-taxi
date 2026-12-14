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

    VoucherQuery.copy_of(purchase_sale_detail_id)
  end
end
