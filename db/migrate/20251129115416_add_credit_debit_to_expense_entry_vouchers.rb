class AddCreditDebitToExpenseEntryVouchers < ActiveRecord::Migration[6.1]
  def up
    add_column :expense_entry_vouchers, :credit, :decimal, precision: 15, scale: 2
    add_column :expense_entry_vouchers, :debit, :decimal, precision: 15, scale: 2

    execute <<~SQL
      UPDATE expense_entry_vouchers
      SET debit = amount,
          credit = 0
      WHERE amount IS NOT NULL
    SQL
  end

  def down
    remove_column :expense_entry_vouchers, :debit
    remove_column :expense_entry_vouchers, :credit
  end
end
