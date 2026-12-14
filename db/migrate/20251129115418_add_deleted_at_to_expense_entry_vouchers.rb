class AddDeletedAtToExpenseEntryVouchers < ActiveRecord::Migration[6.1]
  def change
    add_column :expense_entry_vouchers, :deleted_at, :datetime
    add_index :expense_entry_vouchers, :deleted_at
  end
end
