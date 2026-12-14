class AddDeletedAtToUserGroups < ActiveRecord::Migration[6.1]
  def change
    add_column :user_groups, :deleted_at, :datetime
    add_index :user_groups, :deleted_at
  end
end
