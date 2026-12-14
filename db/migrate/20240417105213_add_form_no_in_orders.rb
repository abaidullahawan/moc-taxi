class AddFormNoInOrders < ActiveRecord::Migration[6.1]
  def change
    add_column :orders, :form_no, :string
  end
end
