# Some company databases (MobileShop tenants among them) recorded
# 20260612120000 as run while it still had an earlier shape: they have the
# salary range, deleted_at, total_cogs and the sale/purchase quantities, but
# not stock_value, stock_quantity or materials_consumed, and their money
# columns are still float. The v2 profit report form and calculate_totals!
# need all three columns, so the new-report page failed there. Since the
# version is already recorded, that migration never runs again; this one
# brings every database to the same profit_reports shape.
#
# Tenant schemas differ, so every step is guarded on its own (MySQL does not
# roll DDL back; a half-run must finish on a retry).
class EnsureProfitReportV2Columns < ActiveRecord::Migration[7.1]
  MONEY    = { precision: 18, scale: 2 }.freeze
  QUANTITY = { precision: 18, scale: 3 }.freeze

  COLUMNS = {
    salary_from: [:datetime, {}],
    salary_to: [:datetime, {}],
    total_salary: [:decimal, MONEY],
    deleted_at: [:datetime, {}],
    total_cogs: [:decimal, MONEY],
    stock_value: [:decimal, MONEY],
    sale_quantity: [:decimal, QUANTITY],
    purchase_quantity: [:decimal, QUANTITY],
    stock_quantity: [:decimal, QUANTITY],
    materials_consumed: [:boolean, { default: false, null: false }]
  }.freeze

  DECIMALS = {
    total_sale: MONEY, total_purchase: MONEY, total_expense: MONEY,
    miscellaneous_amount: MONEY, total_salary: MONEY, total_cogs: MONEY,
    stock_value: MONEY, sale_quantity: QUANTITY, purchase_quantity: QUANTITY,
    stock_quantity: QUANTITY
  }.freeze

  def up
    return unless table_exists?(:profit_reports)

    COLUMNS.each do |name, (type, options)|
      add_column :profit_reports, name, type, **options unless column_exists?(:profit_reports, name)
    end

    add_index :profit_reports, :deleted_at unless index_exists?(:profit_reports, :deleted_at)

    DECIMALS.each do |name, options|
      column = connection.columns(:profit_reports).find { |c| c.name == name.to_s }
      next if column.nil? || column.type == :decimal

      change_column :profit_reports, name, :decimal, **options
    end
  end

  # Only fills in what 20260612120000 should already have done; rolling that
  # migration back removes the columns.
  def down; end
end
