class AddCreditLimitToStaffs < ActiveRecord::Migration[6.1]
  def change
    add_column :staffs, :credit_limit, :decimal, precision: 15, scale: 2
  end
end
