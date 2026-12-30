# frozen_string_literal: true

# Paths for the order screens since the order split. The pos/orders templates
# serve both Pos::SaleOrdersController and Pos::PurchaseOrdersController, so they
# name a side (sale: true / false), or pass the order, instead of a route.
#
# List routes live under the tenant namespace (/taxi/sale_orders, /pos/..., etc.).
module OrdersRoutingHelper
  def orders_list_path(sale:, **params)
    if orders_route_namespace == 'taxi'
      flat = sale ? :flattened_sale_orders_path : :flattened_purchase_orders_path
      return public_send(flat, **params) if respond_to?(flat)
    end

    public_send(order_route_helper(sale, :index), **params)
  end

  # Flat /sale_orders and /purchase_orders are index-only (GET). Creates POST
  # to the tenant collection (/taxi/sale_orders, etc.).
  def orders_create_path(sale:, **params)
    public_send(order_route_helper(sale, :create), **params)
  end

  def new_order_record_path(sale:, **params)
    public_send(order_route_helper(sale, :new), **params)
  end

  def order_record_path(order, **params)
    public_send(order_route_helper(order.is_a?(SaleOrder), :show), order, **params)
  end

  def edit_order_record_path(order, **params)
    public_send(order_route_helper(order.is_a?(SaleOrder), :edit), order, **params)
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
    d = v2_route_namespace
    return '#' if d.blank?

    v2_route("new_v2_#{d}_#{side}_path", **opts)
  end

  # Cancel / Restore (Pos::OrdersController#cancel_order): one PATCH toggles it.
  def cancel_order_record_path(order)
    public_send(order_route_helper(order.is_a?(SaleOrder), :cancel_order), order)
  end

  def order_history_path(sale:, **params)
    public_send(order_route_helper(sale, :view_history), **params)
  end

  # An archived order's Restore / Delete permanently.
  def restore_order_record_path(order)
    public_send(order_route_helper(order.is_a?(SaleOrder), :restore), order)
  end

  def really_destroy_order_record_path(order)
    public_send(order_route_helper(order.is_a?(SaleOrder), :really_destroy), order)
  end

  # The list's actions on the ticked rows: bulk_destroy, bulk_restore,
  # bulk_really_destroy.
  def orders_bulk_path(action, sale:, **params)
    ns = orders_route_namespace
    url_for(controller: "/#{ns}/#{sale ? 'sale' : 'purchase'}_orders", action: action, only_path: true, **params)
  end

  # /:namespace/sale_orders — the namespace registered in routes.rb for this install.
  def orders_route_namespace
    @orders_route_namespace ||= tenant_route_namespace('sale_orders')
  end

  private

  def order_route_helper(sale, action)
    ns = orders_route_namespace
    base = sale ? 'sale_order' : 'purchase_order'
    collection = sale ? 'sale_orders' : 'purchase_orders'

    name = case action
           when :index, :create then "#{ns}_#{collection}_path"
           when :new then "new_#{ns}_#{base}_path"
           when :show then "#{ns}_#{base}_path"
           when :edit then "edit_#{ns}_#{base}_path"
           when :cancel_order then "cancel_order_#{ns}_#{base}_path"
           when :view_history then "view_history_#{ns}_#{collection}_path"
           when :restore then "restore_#{ns}_#{base}_path"
           when :really_destroy then "really_destroy_#{ns}_#{base}_path"
           else
             raise ArgumentError, "unknown order route action: #{action}"
           end

    name.to_sym
  end
end