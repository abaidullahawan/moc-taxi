# A daily production is booked as a Settlement of kind Production (purchase
# side, no money): its lines take the raw materials out of stock and put the
# produced quantity into the product's. daily_productions.settlement_id is that
# voucher. See DailyProduction#sync_settlement!.
#
# Before this, a run moved stock itself and recorded what it took in
# daily_production_materials.stock_quantity (migration 20261014130000, never
# deployed). Whatever a run took that way is given back here, logged against
# the run, so that its settlement -- made by bin/rails daily_productions:settle
# or the run's next save -- takes it once, not twice. The column then goes.
#
# Tenant schemas differ, so every step is guarded on its own (MySQL does not
# roll DDL back; a half-run must finish on a retry).
class LinkDailyProductionsToSettlements < ActiveRecord::Migration[7.1]
  def up
    if table_exists?(:daily_productions)
      add_column :daily_productions, :settlement_id, :bigint unless column_exists?(:daily_productions, :settlement_id)
      add_index :daily_productions, :settlement_id unless index_exists?(:daily_productions, :settlement_id)
    end

    return unless table_exists?(:daily_production_materials) &&
                  column_exists?(:daily_production_materials, :stock_quantity)

    give_back_direct_stock
    remove_column :daily_production_materials, :stock_quantity
  end

  def down
    if table_exists?(:daily_production_materials) && !column_exists?(:daily_production_materials, :stock_quantity)
      add_column :daily_production_materials, :stock_quantity, :decimal, precision: 15, scale: 3
    end
    return unless table_exists?(:daily_productions)

    remove_index :daily_productions, :settlement_id if index_exists?(:daily_productions, :settlement_id)
    remove_column :daily_productions, :settlement_id if column_exists?(:daily_productions, :settlement_id)
  end

  private

  # Each product's / item's share back, one stock log row each, as the app
  # writes them (ProductStockLog), with the run as the cause.
  def give_back_direct_stock
    now = "'#{connection.quoted_date(Time.current)}'"
    rows = select_rows(<<~SQL)
      SELECT daily_production_id, item_id, product_id, stock_quantity
      FROM daily_production_materials
      WHERE stock_quantity > 0
    SQL
    rows.group_by { |run_id, item_id, product_id, _| [run_id, item_id.present? ? 'Item' : 'Product', item_id || product_id] }
        .each do |(run_id, type, stockable_id), taken|
      next if stockable_id.blank?

      table = type == 'Item' ? 'items' : 'products'
      next unless table_exists?(table)

      quantity = taken.sum { |row| row[3].to_d }
      before = select_value("SELECT stock FROM #{table} WHERE id = #{stockable_id.to_i}")
      next if before.nil? && select_value("SELECT COUNT(*) FROM #{table} WHERE id = #{stockable_id.to_i}").to_i.zero?

      after = before.to_d + quantity
      execute("UPDATE #{table} SET stock = #{after.to_f}, updated_at = #{now} WHERE id = #{stockable_id.to_i}")
      next unless table_exists?(:product_stock_logs)

      execute(<<~SQL)
        INSERT INTO product_stock_logs
          (stockable_type, stockable_id, quantity, stock_before, stock_after, user_name,
           source_type, source_id, note, created_at, updated_at)
        VALUES
          (#{connection.quote(type)}, #{stockable_id.to_i}, #{quantity.to_f}, #{before.to_f}, #{after.to_f}, 'System',
           'DailyProduction', #{run_id.to_i}, 'Handed to its production settlement',
           #{now}, #{now})
      SQL
    end
  end
end
