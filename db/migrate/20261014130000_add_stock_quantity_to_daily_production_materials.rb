# What each daily production row has taken out of its product's or raw item's
# stock. A save moves stock by the difference between this and the quantity
# now used, and a delete gives it back, so a run is never charged twice and a
# row that took nothing (one saved before stock was moved, or whose material
# had been deleted) gives nothing back.
#
# Guarded on its own, as every tenant migration is (MySQL does not roll DDL
# back; a half-run must finish on a retry).
class AddStockQuantityToDailyProductionMaterials < ActiveRecord::Migration[7.1]
  def up
    return unless table_exists?(:daily_production_materials)

    unless column_exists?(:daily_production_materials, :stock_quantity)
      add_column :daily_production_materials, :stock_quantity, :decimal, precision: 15, scale: 3
    end
  end

  def down
    return unless table_exists?(:daily_production_materials)

    remove_column :daily_production_materials, :stock_quantity if column_exists?(:daily_production_materials, :stock_quantity)
  end
end
