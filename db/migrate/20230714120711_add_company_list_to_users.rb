class AddCompanyListToUsers < ActiveRecord::Migration[6.1]
  def change
    add_column :users, :company_list, :json, if_not_exists: true
  end
end
