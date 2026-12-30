# frozen_string_literal: true

# Paths to a split voucher (Sale, Purchase, SaleReturn, PurchaseReturn,
# Settlement) from screens that list vouchers of every kind: ledgers, payments,
# reports. Each table is its own resource under the tenant's v2 namespace, the
# way the voucher lists link their rows (v2_route resolves the flattened
# route where one serves it). OrdersRoutingHelper does the same for orders.
module VoucherRoutingHelper
  VOUCHER_RESOURCES = {
    'Sale' => 'sales_invoice', 'Purchase' => 'purchase',
    'SaleReturn' => 'sale_return', 'PurchaseReturn' => 'purchase_return'
  }.freeze

  def voucher_record_path(voucher, **options)
    target = routable_voucher(voucher)
    return if target.blank?

    v2_route("v2_#{voucher_route_namespace}_#{voucher_resource(target)}_path", target, **options)
  end

  def edit_voucher_record_path(voucher, **options)
    target = routable_voucher(voucher)
    return if target.blank?

    v2_route("edit_v2_#{voucher_route_namespace}_#{voucher_resource(target)}_path", target, **options)
  end

  # A new return of +voucher+ (a Sale or a Purchase), opened with what is left
  # of it to return -- the invoice lists' "Create return".
  def new_voucher_return_path(voucher, **options)
    target = routable_voucher(voucher)
    return if target.blank?

    resource = { 'Sale' => 'sale_return', 'Purchase' => 'purchase_return' }.fetch(target.class.name)
    v2_route("new_v2_#{voucher_route_namespace}_#{resource}_path", return_id: target.id, **options)
  end

  # The voucher's list filtered to it by id (the filter bar's "ID" field), on
  # the Archived tab for an archived one, whose filters are d[...].
  def voucher_list_filtered_path(voucher)
    target = routable_voucher(voucher)
    return if target.blank?

    filter = if target.try(:deleted_at)
               { tab: 'archived', d: { id_eq: target.id } }
             else
               { q: { id_eq: target.id } }
             end
    v2_route("v2_#{voucher_route_namespace}_#{voucher_resource(target).pluralize}_path", **filter)
  end

  # The permission module the voucher's own screens check (check_access goes
  # by controller name): sales_invoices, purchases, sale_returns,
  # purchase_returns, sale_settlements, purchase_settlements.
  def voucher_module_name(voucher)
    target = routable_voucher(voucher)
    return if target.blank?

    voucher_resource(target).pluralize
  end

  # What the voucher is called on screen: its kind ("Sale", "OutWard",
  # "Purchase Return" ...), or "Damage" / "Settlement" for a settlement.
  def voucher_label(voucher)
    voucher.kind.to_s.titleize
  end

  private

  # Legacy invoices still named on old rows (expense_entries.expenseable,
  # paymentable_type PurchaseSaleDetail) open as their split copy.
  def routable_voucher(voucher)
    return if voucher.blank?
    return voucher unless voucher.is_a?(PurchaseSaleDetail)

    VoucherQuery.copy_of(voucher.id)
  end

  def voucher_resource(voucher)
    return "#{voucher.direction}_settlement" if voucher.is_a?(Settlement)

    VOUCHER_RESOURCES.fetch(voucher.class.name)
  end

  def voucher_route_namespace
    v2_route_namespace
  end
end
