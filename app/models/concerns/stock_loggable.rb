# frozen_string_literal: true

# Logs every change to a Product's or Item's stock into product_stock_logs.
# (A Stock Detail row, ProductStock, logs its own changes against its product;
# see there.)
#
# A model callback rather than calls at each writer: stock is changed from
# the voucher lines, the legacy invoice screens, stock exchanges, kiln
# production, the edit forms and bulk import, and all of them go through
# save / update, so nothing is missed. Writers that skip callbacks
# (update_all, increment!) must call ProductStockLog.record! themselves.
module StockLoggable
  extend ActiveSupport::Concern

  # The note on a product's first row; ProductStockMovement reads it back as
  # the product's opening stock.
  OPENING_STOCK_NOTE = 'Opening stock'

  included do
    has_many :stock_logs, class_name: 'ProductStockLog', as: :stockable

    after_create :log_opening_stock
    after_update :log_stock_change, if: :saved_change_to_stock?
  end

  private

  def log_opening_stock
    ProductStockLog.capture(self, 0, stock, note: OPENING_STOCK_NOTE)
  end

  def log_stock_change
    before, after = saved_change_to_stock
    ProductStockLog.capture(self, before, after)
  end
end
