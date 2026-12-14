class AddCodeAndParentToKeeprAccounts < ActiveRecord::Migration[6.1]
  def change
    add_column :keepr_accounts, :code, :string
    add_column :keepr_accounts, :parent_id, :integer
    add_column :keepr_accounts, :extra_settings, :json
    add_column :keepr_accounts, :comment, :text
  end
end
