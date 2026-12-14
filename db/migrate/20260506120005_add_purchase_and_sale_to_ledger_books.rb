# frozen_string_literal: true

class AddPurchaseAndSaleToLedgerBooks < ActiveRecord::Migration[6.1]
  def change
    add_column :ledger_books, :purchase_id, :bigint, if_not_exists: true
    add_column :ledger_books, :sale_id, :bigint, if_not_exists: true

    add_index :ledger_books, :purchase_id, name: "index_ledger_books_on_purchase_id", if_not_exists: true
    add_index :ledger_books, :sale_id, name: "index_ledger_books_on_sale_id", if_not_exists: true
  end
end
