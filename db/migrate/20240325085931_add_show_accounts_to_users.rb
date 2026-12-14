class AddShowAccountsToUsers < ActiveRecord::Migration[6.1]
  def change
    add_column :users, :show_accounts, :boolean
  end
end
