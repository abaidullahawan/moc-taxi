# frozen_string_literal: true

class AddPaymentFieldsToMaintenances < ActiveRecord::Migration[7.1]
  def change
    unless column_exists?(:maintenances, :account_id)
      add_column :maintenances, :account_id, :integer
      add_index :maintenances, :account_id
    end
    add_column :maintenances, :debit, :decimal, precision: 15, scale: 2 unless column_exists?(:maintenances, :debit)
  end
end