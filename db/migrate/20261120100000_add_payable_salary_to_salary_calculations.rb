# frozen_string_literal: true

class AddPayableSalaryToSalaryCalculations < ActiveRecord::Migration[6.1]
  def change
    add_column :salary_calculations, :payable_salary, :decimal,
               precision: 15, scale: 2, null: true
  end
end