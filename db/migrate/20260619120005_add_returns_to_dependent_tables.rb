# frozen_string_literal: true

# Returns now live in their own tables (sale_returns / purchase_returns), so the
# id-based dependent associations need their own FK columns alongside the
# existing purchase_id / sale_id ones added when Purchase & Sale were split.
#
# The polymorphic dependents (payments, expense_entries, follow_ups, links,
# contacts) key off *_type / *_id and need no schema change — the new model
# class names route them automatically.
class AddReturnsToDependentTables < ActiveRecord::Migration[6.1]
  def change
    add_column :ledger_books, :sale_return_id, :bigint, if_not_exists: true
    add_column :ledger_books, :purchase_return_id, :bigint, if_not_exists: true
    add_index :ledger_books, :sale_return_id, name: "index_ledger_books_on_sale_return_id", if_not_exists: true
    add_index :ledger_books, :purchase_return_id, name: "index_ledger_books_on_purchase_return_id", if_not_exists: true

    add_column :salary_details, :sale_return_id, :bigint, if_not_exists: true
    add_column :salary_details, :purchase_return_id, :bigint, if_not_exists: true
    add_index :salary_details, :sale_return_id, name: "index_salary_details_on_sale_return_id", if_not_exists: true
    add_index :salary_details, :purchase_return_id, name: "index_salary_details_on_purchase_return_id", if_not_exists: true

    add_column :product_warranties, :sale_return_id, :bigint, if_not_exists: true
    add_column :product_warranties, :purchase_return_id, :bigint, if_not_exists: true
    add_index :product_warranties, :sale_return_id, name: "index_product_warranties_on_sale_return_id", if_not_exists: true
    add_index :product_warranties, :purchase_return_id, name: "index_product_warranties_on_purchase_return_id", if_not_exists: true
  end
end
