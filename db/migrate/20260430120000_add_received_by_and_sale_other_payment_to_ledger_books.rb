# frozen_string_literal: true

class AddReceivedByAndSaleOtherPaymentToLedgerBooks < ActiveRecord::Migration[6.1]
  def change
    add_column :ledger_books, :received_by, :string
    add_column :ledger_books, :sale_other_payment, :integer
  end
end
