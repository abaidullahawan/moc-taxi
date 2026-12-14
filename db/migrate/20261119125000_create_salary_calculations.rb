# frozen_string_literal: true

class CreateSalaryCalculations < ActiveRecord::Migration[6.1]
  def change
    create_table :salary_calculations do |t|
      t.references :staff, null: false, foreign_key: true, type: :integer
      t.date :month_on, null: false
      t.decimal :lunch_payment, precision: 15, scale: 2, default: 0, null: false
      t.decimal :overtime, precision: 15, scale: 2, default: 0, null: false
      t.text :comment
      t.string :code

      t.timestamps
    end

    add_index :salary_calculations, %i[staff_id month_on], unique: true,
              name: 'index_salary_calculations_on_staff_and_month'
  end
end
