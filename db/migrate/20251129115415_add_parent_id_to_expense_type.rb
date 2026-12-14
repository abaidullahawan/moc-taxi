class AddParentIdToExpenseType < ActiveRecord::Migration[6.1]
  def up
    add_column :expense_types, :parent_id, :integer, null: true unless column_exists?(:expense_types, :parent_id)
    add_foreign_key :expense_types, :expense_types,
                    column: :parent_id, on_delete: :nullify, if_not_exists: true

    add_index :expense_types, :parent_id, if_not_exists: true unless index_exists?(:expense_types, :parent_id)
    add_index :expense_types, [:parent_id, :title],
              unique: true,
              name: 'index_expense_types_on_parent_id_and_title',
              if_not_exists: true unless index_exists?(:expense_types, [:parent_id, :title], name: 'index_expense_types_on_parent_id_and_title')
  end

  def down
    remove_foreign_key :expense_types, :expense_types if foreign_key_exists?(:expense_types, :expense_types)
    # remove_index :expense_types, name: 'index_expense_types_on_parent_id_and_title' if index_exists?(:expense_types, name: 'index_expense_types_on_parent_id_and_title')
    remove_index :expense_types, :parent_id if index_exists?(:expense_types, :parent_id)
    remove_column :expense_types, :parent_id if column_exists?(:expense_types, :parent_id)
  end
end
# RAILS_ENV=production_dayim_marketing bundle  exec rails db:migrate:redo VERSION=20251129115415