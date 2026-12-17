# frozen_string_literal: true

# Eagerly load order-split controllers so /taxi/sale_orders and
# /taxi/purchase_orders resolve even on a cold Spring process.
Rails.application.config.to_prepare do
  Taxi::SaleOrdersController
  Taxi::PurchaseOrdersController
end