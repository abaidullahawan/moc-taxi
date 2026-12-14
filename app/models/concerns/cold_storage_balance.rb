# Stock arithmetic for racked cold storage.
#
# A "lot" is one customer's goods identified by (sys_user, product, marka,
# challan). Its remaining stock is the inward quantity minus every outward
# recorded against it. This used to live on PurchaseSaleItem, where both sides
# were rows in the same table separated by the parent's transaction_type; now
# inwards and outwards are separate tables and the join says what it means.
module ColdStorageBalance
  module_function

  # Canonical grouping key for a lot.
  #
  # MySQL compares marka/challan_no under utf8mb4_unicode_ci, which ignores case
  # and trailing spaces, so "PLASTIC KPS" and "plastic kps " are the same marka
  # to every WHERE clause here. Ruby Hash lookups are exact, so any receipt-count
  # hash keyed off raw column values must be normalised the same way -- otherwise
  # a row whose casing differs misses the hash, reads back a count of 0 and
  # wrongly takes the single-receipt branch in .outwards_for_inward, showing
  # another receipt's outwards as its own.
  def key(product_id, marka, challan_no)
    [product_id, marka.to_s.strip.downcase, challan_no.to_s.strip.downcase]
  end

  # Attribute outward rows to a single inward receipt.
  #
  # `outward_scope` must already be filtered to the same lot. When only one
  # inward receipt exists for that lot, every matching outward belongs to it
  # (legacy behaviour, independent of inward_date). When several receipts share
  # the same marka+challan, an outward is attributed to the receipt whose in-date
  # matches the outward's recorded inward_date, so each receipt shows only its
  # own outwards instead of the whole shared list.
  def outwards_for_inward(inward, outward_scope, receipt_count)
    return outward_scope if receipt_count.to_i <= 1

    in_date = inward.cold_storage_inward&.created_at&.to_date
    outward_scope.where('DATE(cold_storage_outward_items.inward_date) = ?', in_date)
  end

  # Recompute and store balance_qty for every inward row of a lot.
  # Outwards are attributed per receipt via .outwards_for_inward so that two
  # inward receipts sharing the same marka+challan don't each subtract the full
  # outward total (which produced negative balances).
  def recompute(sys_user_id:, product_id:, marka:, challan_no:)
    return if sys_user_id.blank? || product_id.blank?

    outwards = ColdStorageOutwardItem
               .joins(:cold_storage_outward)
               .where(cold_storage_outwards: { sys_user_id: sys_user_id },
                      product_id: product_id, marka: marka, challan_no: challan_no)

    inwards = ColdStorageInwardItem
              .joins(:cold_storage_inward)
              .where(cold_storage_inwards: { sys_user_id: sys_user_id },
                     product_id: product_id, marka: marka, challan_no: challan_no)
              .includes(:cold_storage_inward)
              .to_a

    receipt_count = inwards.size
    inwards.each do |inward|
      out_sum = outwards_for_inward(inward, outwards, receipt_count).sum(:stock_qty).to_f
      # update_column skips callbacks (no recursion) and validations/timestamps
      inward.update_column(:balance_qty, inward.quantity.to_f - out_sum)
    end
  end

  # Stock still held for a lot: everything in, minus everything out.
  def remaining_for(sys_user_id:, product_id:, marka:, challan_no:)
    scope = lambda do |model, association, table|
      model.joins(association)
           .where(table => { sys_user_id: sys_user_id },
                  product_id: product_id, marka: marka, challan_no: challan_no)
           .sum(:stock_qty).to_f
    end

    in_qty = scope.call(ColdStorageInwardItem, :cold_storage_inward, :cold_storage_inwards)
    out_qty = scope.call(ColdStorageOutwardItem, :cold_storage_outward, :cold_storage_outwards)
    in_qty - out_qty
  end

  # Mixed into both racked item models: keeps balance_qty current whenever a row
  # is created, updated or destroyed.
  module Sync
    extend ActiveSupport::Concern

    included do
      after_save :sync_cold_storage_balance
      after_destroy :sync_cold_storage_balance
    end

    def sync_cold_storage_balance
      owner = cold_storage_document
      return unless owner

      ColdStorageBalance.recompute(
        sys_user_id: owner.sys_user_id, product_id: product_id,
        marka: marka, challan_no: challan_no
      )

      # If a key field was edited, also refresh the OLD lot so its inward rows heal.
      return unless saved_change_to_product_id? || saved_change_to_marka? || saved_change_to_challan_no?

      ColdStorageBalance.recompute(
        sys_user_id: owner.sys_user_id,
        product_id: saved_change_to_product_id? ? saved_change_to_product_id.first : product_id,
        marka: saved_change_to_marka? ? saved_change_to_marka.first : marka,
        challan_no: saved_change_to_challan_no? ? saved_change_to_challan_no.first : challan_no
      )
    end
  end
end
