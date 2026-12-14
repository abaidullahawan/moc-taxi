# frozen_string_literal: true

# Raw Material Stock Log (/stock_logs/raw_materials), under Production in the
# sidebar: every change to a raw item's stock (Item, the app's "Raw Material").
# Products' changes are the Stock Logs page under Products
# (V2::Zerobase::ProductStockLogsController), whose filters, figures and
# template this reuses, held to raw items. Shares its permission
# (product_stock_logs, ApplicationController#check_access).
class StockLogsController < V2::Zerobase::ProductStockLogsController
  def raw_materials
    @stock_kind = { title: 'Raw Material Stock Log', icon: 'fa-cubes', path: raw_materials_stock_logs_path }
    index
    render 'v2/zerobase/product_stock_logs/index'
  end

  private

  def stockable_scope
    logs = ProductStockLog.where(stockable_type: 'Item')
    id = params[:item_id].to_s
    id.match?(/\A\d+\z/) ? logs.where(stockable_id: id) : logs
  end
end
