# The products list's Buffer: a quantity a product's stock carries beyond what
# its vouchers explain (stock that predates them, a count correction), saved
# from the Mismatch tab so the product stops showing as a mismatch. Counted on
# the In side (ProductStockMovement). Same column as the old pos app's, so a
# tenant imported from it already has it.
#
# Tenant schemas differ, so every step is guarded on its own (MySQL does not
# roll DDL back; a half-run must finish on a retry).
class AddBufferQtyToProducts < ActiveRecord::Migration[7.1]
  def up
    return unless table_exists?(:products)

    add_column :products, :buffer_qty, :float, default: 0.0 unless column_exists?(:products, :buffer_qty)
  end

  def down
    return unless table_exists?(:products)

    remove_column :products, :buffer_qty if column_exists?(:products, :buffer_qty)
  end
end
