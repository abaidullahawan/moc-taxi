# frozen_string_literal: true

# The legacy invoice and order screens, retired by the move to the split
# tables (VoucherSplit::Backfill / OrderSplit::Backfill copied their data).
# A page opens the screen that now does the same job, so bookmarks, printed
# links and old QR codes keep working; anything that would write is turned
# away, because nothing may write the legacy tables any more.
#
# Each controller names where its pages went in #retired_screen_path (nil:
# the dashboard). Include it first in the class body so the redirect runs
# before the controller's own callbacks load legacy records.
module RetiredLegacyScreen
  extend ActiveSupport::Concern

  included do
    before_action :leave_retired_screen
  end

  private

  def leave_retired_screen
    path = retired_screen_path.presence || root_path
    return redirect_to(path) if request.get? || request.head?

    redirect_to path, alert: 'This screen has been replaced and nothing was saved. Please make the change here.'
  end

  # The split invoice a legacy one (a purchase_sale_details id) was copied into.
  def retired_voucher_path(legacy_id, edit: false, **options)
    copy = VoucherQuery.copy_of(legacy_id)
    return unless copy

    edit ? helpers.edit_voucher_record_path(copy, **options) : helpers.voucher_record_path(copy, **options)
  end

  # A split invoice list or form: resource is sales_invoice, purchase,
  # sale_return or purchase_return.
  def retired_voucher_list_path(resource, **options)
    v2_route("v2_#{@pos_setting_sys_type_downcase}_#{resource.to_s.pluralize}_path", **options)
  end

  def retired_new_voucher_path(resource, **options)
    v2_route("new_v2_#{@pos_setting_sys_type_downcase}_#{resource}_path", **options)
  end

  # A legacy order id names the same order on its side (OrderSplit keeps ids).
  # Printed QR codes carry the guid instead. It must not reach an id lookup:
  # a guid that starts with digits would cast to that number and open someone
  # else's order.
  def retired_order_path(legacy_id, edit: false, **options)
    key = legacy_id.to_s.match?(/\D/) ? :guid : :id
    order = SaleOrder.find_by(key => legacy_id) || PurchaseOrder.find_by(key => legacy_id)
    return unless order

    edit ? helpers.edit_order_record_path(order, **options) : helpers.order_record_path(order, **options)
  end

  # The legacy invoice screens (PurchaseSaleDetailsController and the pos/
  # one): an invoice opens its copy, a list or form the split one of its side.
  module Invoices
    extend ActiveSupport::Concern
    include RetiredLegacyScreen

    # purchase_sale_details.transaction_type integers of the legacy return lists.
    RETURN_TYPES = { 'SaleReturn' => :sale_return, 'PurchaseReturn' => :purchase_return }.freeze

    private

    def retired_screen_path
      case action_name
      when 'show', 'edit', 'update', 'destroy'
        retired_voucher_path(params[:id], edit: action_name == 'edit', pdf: params[:pdf].presence) ||
          retired_voucher_list_path(retired_invoice_resource)
      when 'new'
        retired_new_invoice_path
      else
        retired_voucher_list_path(retired_invoice_resource)
      end
    end

    def retired_new_invoice_path
      if params[:purchase_sale_type] == 'SaleReturn' && params[:purchase_sale_detail_id].present?
        return retired_new_voucher_path(:sale_return, return_id: VoucherQuery.copy_of(params[:purchase_sale_detail_id])&.id)
      end
      if params[:duplicate].present? && (copy = VoucherQuery.copy_of(params[:id]))
        return retired_new_voucher_path(VoucherRoutingHelper::VOUCHER_RESOURCES.fetch(copy.class.name),
                                        duplicate: true, id: copy.id)
      end

      retired_new_voucher_path(retired_invoice_resource, order_id: params[:order_id].presence)
    end

    # The list the legacy page was showing: sales (?sale / transaction_type
    # sale), returns (q[transaction_type_eq]), purchases otherwise.
    def retired_invoice_resource
      type = VoucherQuery.type_name(params.dig(:q, :transaction_type_eq))
      return RETURN_TYPES[type] if RETURN_TYPES.key?(type)

      sale = params[:sale].present? || params[:transaction_type].to_s.casecmp?('sale') ||
             VoucherQuery::SALE_KINDS.include?(type.to_s)
      sale ? :sales_invoice : :purchase
    end
  end

  # A legacy screen of a single voucher kind (the per-type sale_returns and
  # purchase_returns controllers): each names it in #retired_resource.
  module SingleVoucher
    extend ActiveSupport::Concern
    include RetiredLegacyScreen

    private

    def retired_screen_path
      case action_name
      when 'show', 'edit', 'update', 'destroy'
        retired_voucher_path(params[:id], edit: action_name == 'edit') || retired_voucher_list_path(retired_resource)
      when 'new' then retired_new_voucher_path(retired_resource)
      else retired_voucher_list_path(retired_resource)
      end
    end
  end

  # The legacy order screens (OrdersController, OrderSalesController,
  # OrderPurchasesController, OrderItemsController): an order opens on its
  # side, a list or form goes to the side's screen.
  module Orders
    extend ActiveSupport::Concern
    include RetiredLegacyScreen

    private

    def retired_screen_path
      sale = retired_order_sale_side?
      case action_name
      when 'show', 'edit', 'update', 'destroy', 'booking_print', 'transfer'
        retired_order_path(params[:id], edit: action_name == 'edit', **request.query_parameters.symbolize_keys) ||
          helpers.orders_list_path(sale: sale)
      when 'new'
        helpers.new_order_record_path(sale: sale)
      when 'view_history'
        helpers.order_history_path(sale: sale)
      else
        helpers.orders_list_path(sale: sale)
      end
    end

    def retired_order_sale_side?
      return true if controller_name == 'order_sales'
      return false if controller_name == 'order_purchases'

      params[:sale].present? || params[:transaction_type].to_s.casecmp?('sale')
    end
  end
end
