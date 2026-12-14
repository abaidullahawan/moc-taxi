class AddManagerIdToUsers < ActiveRecord::Migration[6.1]
  def change
    unless column_exists?(:users, :manager_id)
      add_reference :users, :manager
    #   add_index :users, :manager_id
    end
  end
end
