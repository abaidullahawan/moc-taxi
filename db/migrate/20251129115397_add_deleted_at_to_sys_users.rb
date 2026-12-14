class AddDeletedAtToSysUsers < ActiveRecord::Migration[6.1]
  def change
    add_column :sys_users, :deleted_at, :datetime
    add_index :sys_users, :deleted_at
  end
end
