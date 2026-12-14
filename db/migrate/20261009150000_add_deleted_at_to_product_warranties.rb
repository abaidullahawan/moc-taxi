# A voucher's warranty rows (its serials) are archived with it and restored
# with it, as its lines, payment and ledger entry are (acts_as_paranoid).
# Archiving used to hard-delete them, so a restored sale return came back
# without the serials it had taken back.
#
# Tenant schemas differ, so every step is guarded on its own (MySQL does not
# roll DDL back; a half-run must finish on a retry).
class AddDeletedAtToProductWarranties < ActiveRecord::Migration[7.1]
  def up
    return unless table_exists?(:product_warranties)

    add_column :product_warranties, :deleted_at, :datetime unless column_exists?(:product_warranties, :deleted_at)
    add_index :product_warranties, :deleted_at unless index_exists?(:product_warranties, :deleted_at)
  end

  def down
    return unless table_exists?(:product_warranties)

    remove_index :product_warranties, :deleted_at if index_exists?(:product_warranties, :deleted_at)
    remove_column :product_warranties, :deleted_at if column_exists?(:product_warranties, :deleted_at)
  end
end
