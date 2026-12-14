# frozen_string_literal: true

# Pos sales invoices (v2): the zerobase sales invoice controller, unchanged.
#
# This used to be a standalone copy of V2::Zerobase::PurchasesController taken
# before the sale side was finished there, and it was never brought forward:
# moc-pos serves every sales invoice page (/sales_invoices, /new, /:id, /edit,
# create, update) from V2::Zerobase::SalesInvoicesController, so the copy only
# ever ran here. It had none of what the sale screens were finished with:
#
#   * the converted list (profit total, Sale of the day tab, the filter
#     dropdowns, ticked-row exports) and the converted form/show templates;
#     its own views were half-Bootstrap pages that render on neither shell;
#   * DepositsForVoucher, so deposits never showed on show/edit and edits to
#     them were dropped on update;
#   * require_serials on create/update, check_return_floor, the "already
#     archived" destroy guard, RestoreRefused handling, show of an archived
#     invoice (with_deleted), and the branch inherited from an order or return.
#
# Inheriting keeps one implementation. The per-type subclasses from
# config/initializers/dynamic_controllers.rb still subclass THIS class, so the
# taxi/tower extras and VerticalVoucherFields hook into the same methods
# (index, set_form_collections, permitted_attributes, after_voucher_*).
#
# Views: none of its own. With app/views/v2/pos/sales_invoices gone, _prefixes
# resolves to v2/zerobase/sales_invoices, which renders the shared converted
# templates; a type with its own screens (app/views/v2/<type>/sales_invoices)
# still gets those first.
class V2::Pos::SalesInvoicesController < V2::Zerobase::SalesInvoicesController
end
