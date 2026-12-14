class AddDeletedAtToUserTypes < ActiveRecord::Migration[6.1]
  def change
    add_column :user_types, :deleted_at, :datetime
    add_index :user_types, :deleted_at
  end
end
