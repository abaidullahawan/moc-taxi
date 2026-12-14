class AddMaxDebitAndCreditToPayments < ActiveRecord::Migration[6.1]
  def change
    add_column :payments, :max_debit, :float
    add_column :payments, :max_credit, :float
  end
end
