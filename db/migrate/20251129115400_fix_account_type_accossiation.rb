class FixAccountTypeAccossiation < ActiveRecord::Migration[6.1]
  def up
    remove_column :accounts, :account_type_id if column_exists?(:accounts, :account_type_id)
    add_reference :accounts, :account_type, foreign_key: true
  end

  def down
    remove_reference :accounts, :account_type, foreign_key: true if column_exists?(:accounts, :account_type_id)
  end
end
