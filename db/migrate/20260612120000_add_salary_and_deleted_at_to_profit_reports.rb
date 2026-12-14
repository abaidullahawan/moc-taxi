# Profit Report v2 schema, all in one migration:
#
# - salary range + total (paid staff salaries are part of the profit equation)
# - deleted_at so reports can be archived/restored from the v2 UI
# - stock-movement profit: profit is based on the stock change
#   ((purchased qty − sold qty) × last cost price, per product) rather than on
#   purchases in the range — goods sold may have been purchased earlier and
#   goods purchased may still be in stock. total_cogs stores the effective
#   COGS (purchases − stock change), quantities make sold/purchased volumes
#   visible.
# - materials_consumed: manufacturing mode — when raw materials are bought
#   and manufactured products sold, consumption is never recorded, so the
#   stock change is fictitious and purchases are charged in full instead.
# - money columns as decimal: the v1 float columns were single precision and
#   silently rounded large totals (e.g. 25,001,861.30 → 25,001,900).
class AddSalaryAndDeletedAtToProfitReports < ActiveRecord::Migration[6.1]
  MONEY    = { precision: 18, scale: 2 }.freeze
  QUANTITY = { precision: 18, scale: 3 }.freeze

  def up
    add_column :profit_reports, :salary_from, :datetime
    add_column :profit_reports, :salary_to, :datetime
    add_column :profit_reports, :total_salary, :decimal, **MONEY
    add_column :profit_reports, :deleted_at, :datetime
    add_column :profit_reports, :total_cogs, :decimal, **MONEY
    add_column :profit_reports, :stock_value, :decimal, **MONEY
    add_column :profit_reports, :sale_quantity, :decimal, **QUANTITY
    add_column :profit_reports, :purchase_quantity, :decimal, **QUANTITY
    add_column :profit_reports, :stock_quantity, :decimal, **QUANTITY
    add_column :profit_reports, :materials_consumed, :boolean, default: false, null: false

    add_index :profit_reports, :deleted_at

    change_column :profit_reports, :total_sale, :decimal, **MONEY
    change_column :profit_reports, :total_purchase, :decimal, **MONEY
    change_column :profit_reports, :total_expense, :decimal, **MONEY
    change_column :profit_reports, :miscellaneous_amount, :decimal, **MONEY
  end

  def down
    change_column :profit_reports, :total_sale, :float
    change_column :profit_reports, :total_purchase, :float
    change_column :profit_reports, :total_expense, :float
    change_column :profit_reports, :miscellaneous_amount, :float

    remove_index :profit_reports, :deleted_at

    %i[salary_from salary_to total_salary deleted_at total_cogs stock_value
       sale_quantity purchase_quantity stock_quantity materials_consumed].each do |col|
      remove_column :profit_reports, col
    end
  end
end
