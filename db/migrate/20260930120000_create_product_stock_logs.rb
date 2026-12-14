# One row per change to a product's or raw item's stock: by how much (+ in,
# - out), from what to what, who made it and what caused it. Written by
# ProductStockLog (see StockLoggable for where the rows come from).
#
# Guarded step by step, so a tenant restored from a dump that already has the
# table (or part of it) is a no-op rather than a failure that stops db:migrate
# for every tenant after it.
class CreateProductStockLogs < ActiveRecord::Migration[6.1]
  INDEXES = {
    %i[stockable_type stockable_id created_at] => { name: 'index_product_stock_logs_on_stockable_and_time' },
    %i[source_type source_id] => {},
    %i[user_id] => {},
    %i[created_at] => {}
  }.freeze

  def up
    unless table_exists?(:product_stock_logs)
      create_table :product_stock_logs do |t|
        # The product or raw item whose stock changed.
        t.string :stockable_type, null: false
        t.bigint :stockable_id, null: false
        # Signed: positive is stock in, negative is stock out.
        t.float :quantity, null: false
        t.float :stock_before
        t.float :stock_after
        # Who. user_name is kept as written so the row still reads after the user
        # is removed; "System" when there was no signed-in user.
        t.bigint :user_id
        t.string :user_name
        # The document that moved the stock, when known (Sale, Purchase,
        # SaleReturn, PurchaseReturn, Settlement, PurchaseSaleDetail, DailyBook...).
        t.string :source_type
        t.bigint :source_id
        # The screen that made the change ("controller_path#action") and the
        # record id it was acting on — the cause when there is no document.
        t.string :origin
        t.string :origin_id
        t.string :note
        t.timestamps
      end
    end

    INDEXES.each do |columns, options|
      add_index :product_stock_logs, columns, **options unless index_exists?(:product_stock_logs, columns, **options)
    end
  end

  def down
    drop_table :product_stock_logs if table_exists?(:product_stock_logs)
  end
end
