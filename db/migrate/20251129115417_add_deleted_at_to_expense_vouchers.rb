class AddDeletedAtToExpenseVouchers < ActiveRecord::Migration[6.1]
  def change
    add_column :expense_vouchers, :deleted_at, :datetime
    add_index :expense_vouchers, :deleted_at
  end
end
