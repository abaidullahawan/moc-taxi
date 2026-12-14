# frozen_string_literal: true

class AddPurchaseAndSaleToSalaryDetails < ActiveRecord::Migration[6.1]
  def change
    add_column :salary_details, :purchase_id, :bigint, if_not_exists: true
    add_column :salary_details, :sale_id, :bigint, if_not_exists: true

    add_index :salary_details, :purchase_id, name: "index_salary_details_on_purchase_id", if_not_exists: true
    add_index :salary_details, :sale_id, name: "index_salary_details_on_sale_id", if_not_exists: true
  end
end
