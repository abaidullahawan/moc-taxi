# frozen_string_literal: true

# Paths for the order screens since the order split. The pos/orders templates
# serve both Pos::SaleOrdersController and Pos::PurchaseOrdersController, so they
# name a side (sale: true / false), or pass the order, instead of a route.
module OrdersRoutingHelper
  def orders_list_path(sale:, **params)
    sale ? pos_sale_orders_path(**params) : pos_purchase_orders_path(**params)
  end

  def new_order_record_path(sale:, **params)
    sale ? new_pos_sale_order_path(**params) : new_pos_purchase_order_path(**params)
  end

  def order_record_path(order, **params)
    order.is_a?(SaleOrder) ? pos_sale_order_path(order, **params) : pos_purchase_order_path(order, **params)
  end

  def edit_order_record_path(order, **params)
    order.is_a?(SaleOrder) ? edit_pos_sale_order_path(order, **params) : edit_pos_purchase_order_path(order, **params)
  end

  # Duplicate: a new order on the order's side, filled from it
  # (Pos::OrdersController#duplicate_order), in the form its Edit opens --
  # product or item lines, with or without GST.
  def duplicate_order_record_path(order)
    mode = if order.order_items.first&.product_id?
             order.with_gst == 'true' ? { product: true, with_gst: true } : { product: true }
           else
             {}
           end
    new_order_record_path(sale: order.is_a?(SaleOrder), duplicate: true, id: order.id, **mode)
  end

  # "Add Delivery": a new sales invoice for a sale order, a new purchase for a
  # purchase order, naming the order and its party. The voucher form fills its
  # lines from the order's when it is the order's first delivery.
  def order_delivery_path(order)
    opts = { order_id: order.id, sys_user_id: order.sys_user_id }
    opts[:product]  = true if order.order_items.first&.product_id?
    opts[:with_gst] = true if order.with_gst == 'true'
    side = order.is_a?(SaleOrder) ? 'sales_invoice' : 'purchase'
    v2_route("new_v2_#{@pos_setting_sys_type_downcase}_#{side}_path", **opts)
  end

  # Cancel / Restore (Pos::OrdersController#cancel_order): one PATCH toggles it.
  def cancel_order_record_path(order)
    order.is_a?(SaleOrder) ? cancel_order_pos_sale_order_path(order) : cancel_order_pos_purchase_order_path(order)
  end

  def order_history_path(sale:, **params)
    sale ? view_history_pos_sale_orders_path(**params) : view_history_pos_purchase_orders_path(**params)
  end

  # An archived order's Restore / Delete permanently.
  def restore_order_record_path(order)
    order.is_a?(SaleOrder) ? restore_pos_sale_order_path(order) : restore_pos_purchase_order_path(order)
  end

  def really_destroy_order_record_path(order)
    order.is_a?(SaleOrder) ? really_destroy_pos_sale_order_path(order) : really_destroy_pos_purchase_order_path(order)
  end

  # The list's actions on the ticked rows: bulk_destroy, bulk_restore,
  # bulk_really_destroy.
  def orders_bulk_path(action, sale:, **params)
    url_for(controller: "/pos/#{sale ? 'sale' : 'purchase'}_orders", action: action, only_path: true, **params)
  end
end
