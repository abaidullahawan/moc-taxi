class AddCompanyTypeToComplaints < ActiveRecord::Migration[6.1]
  def up
    add_column :complaints, :company_type, :string unless column_exists?(:complaints, :company_type)
    add_index :complaints, :company_type unless index_exists?(:complaints, :company_type)
  end

  def down
    remove_index :complaints, :company_type if index_exists?(:complaints, :company_type)
    remove_column :complaints, :company_type if column_exists?(:complaints, :company_type)
  end
end
