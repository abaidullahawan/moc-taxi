# Daily Production: one run of a production formula on a day.
#
#   daily_productions           the run -- formula, date, units produced and
#                               the totals (materials estimated / actually used,
#                               operation cost, total cost)
#   daily_production_materials  one row per formula material: the estimate
#                               (formula quantity x units produced, fixed) and
#                               the quantity actually used, each costed at the
#                               formula's rate
#
# The formula's figures are copied onto the rows (unit_quantity, cost_price,
# unit_operation_cost), so a later edit to the formula does not rewrite a day
# that has already been booked.
#
# Tenant schemas differ, so every step is guarded on its own (MySQL does not
# roll DDL back; a half-run must finish on a retry).
class CreateDailyProductions < ActiveRecord::Migration[7.1]
  TABLE_OPTIONS = { charset: 'utf8mb4', collation: 'utf8mb4_unicode_ci' }.freeze

  COLUMNS = {
    daily_productions: [
      [:production_id, :integer],
      [:product_id, :integer],
      [:date, :date],
      [:quantity, :decimal, { precision: 15, scale: 3 }],
      [:unit_operation_cost, :decimal, { precision: 15, scale: 4 }],
      [:operation_cost, :decimal, { precision: 15, scale: 2 }],
      [:estimated_cost, :decimal, { precision: 15, scale: 2 }],
      [:actual_cost, :decimal, { precision: 15, scale: 2 }],
      [:total_cost, :decimal, { precision: 15, scale: 2 }],
      [:comment, :text]
    ],
    daily_production_materials: [
      [:daily_production_id, :bigint],
      [:material_id, :integer],
      [:item_id, :integer],
      [:product_id, :integer],
      [:unit_quantity, :decimal, { precision: 15, scale: 4 }],
      [:estimated_quantity, :decimal, { precision: 15, scale: 3 }],
      [:actual_quantity, :decimal, { precision: 15, scale: 3 }],
      [:cost_price, :decimal, { precision: 15, scale: 4 }],
      [:estimated_cost, :decimal, { precision: 15, scale: 2 }],
      [:actual_cost, :decimal, { precision: 15, scale: 2 }]
    ]
  }.freeze

  INDEXES = {
    daily_productions: [:production_id, :product_id, :date],
    daily_production_materials: [:daily_production_id, :material_id, :item_id, :product_id]
  }.freeze

  def up
    COLUMNS.each do |table, columns|
      unless table_exists?(table)
        create_table(table, **TABLE_OPTIONS) do |t|
          columns.each { |name, type, options| t.column name, type, **(options || {}) }
          t.timestamps
        end
      end
      # A half-run table gets whatever it is missing.
      columns.each do |name, type, options|
        add_column table, name, type, **(options || {}) unless column_exists?(table, name)
      end
      INDEXES.fetch(table).each do |column|
        add_index table, column unless index_exists?(table, column)
      end
    end
  end

  def down
    COLUMNS.each_key { |table| drop_table table if table_exists?(table) }
  end
end
