# frozen_string_literal: true

# Wording for the voucher screens built from v2/zerobase/purchase_returns (the
# index's filter bar, KPI tiles and records table, and the new/edit form).
# Purchases and sales invoices render those same templates, so only the words
# differ — Supplier vs Customer, Paid vs Received — and they are looked up here
# by @table_name rather than threaded through every render as locals.
module VoucherIndexHelper
  VOUCHER_INDEX_LABELS = {
    'purchase_returns' => {
      paid_field: 'Paid amount',
      party: 'Supplier', party_all: 'All suppliers',
      date_range: 'Returned between',
      entry: 'return', new_label: 'New return',
      total: 'Total returned',
      settled: 'Settled', settled_hint: 'Amount already credited back',
      balance_hint: 'Still to be settled',
      adjustments: 'Discount & VAT',
      amount_col: 'Amount',
      # "Add payment": the supplier paying the return back later (DepositsForVoucher).
      deposit: 'payment', deposits_title: 'Later payments', deposits_after: 'the return',
      icon: 'fa-rotate-left',
      empty_title: 'No purchase returns yet',
      archived_subtitle: 'Deleted purchase returns appear here and can be restored.'
    },
    # A sale return's `amount` is cash paid back to the customer.
    'sale_returns' => {
      paid_field: 'Paid amount',
      party: 'Customer', party_all: 'All customers',
      date_range: 'Returned between',
      entry: 'return', new_label: 'New return',
      total: 'Total returned',
      settled: 'Paid back', settled_hint: 'Amount already paid back to customers',
      balance_hint: 'Still to be settled',
      adjustments: 'Discount & VAT',
      amount_col: 'Paid',
      # "Add payment": paying the customer back later (DepositsForVoucher).
      deposit: 'payment', deposits_title: 'Later payments', deposits_after: 'the return',
      icon: 'fa-rotate-left',
      empty_title: 'No sale returns yet',
      archived_subtitle: 'Deleted sale returns appear here and can be restored.'
    },
    'purchases' => {
      paid_field: 'Paid amount',
      party: 'Supplier', party_all: 'All suppliers',
      date_range: 'Purchased between',
      entry: 'purchase', new_label: 'New purchase',
      total: 'Total purchased',
      settled: 'Paid', settled_hint: 'Amount already paid to suppliers',
      balance_hint: 'Still to be paid',
      adjustments: 'Discount & VAT',
      amount_col: 'Paid',
      # "Add payment": paid to the supplier after the purchase (DepositsForVoucher).
      deposit: 'payment', deposits_title: 'Later payments', deposits_after: 'the purchase',
      icon: 'fa-cart-shopping',
      empty_title: 'No purchases yet',
      archived_subtitle: 'Deleted purchases appear here and can be restored.'
    },
    'sales_invoices' => {
      paid_field: 'Received amount',
      party: 'Customer', party_all: 'All customers',
      date_range: 'Invoiced between',
      entry: 'invoice', new_label: 'New invoice',
      total: 'Total invoiced',
      settled: 'Received', settled_hint: 'Amount already received from customers',
      balance_hint: 'Still to be received',
      adjustments: 'Discount & WHT',
      amount_col: 'Received',
      # "Add Deposit": received from the customer after the sale (DepositsForVoucher).
      deposit: 'deposit', deposits_title: 'Deposits', deposits_after: 'the sale',
      icon: 'fa-file-invoice',
      empty_title: 'No sales invoices yet',
      archived_subtitle: 'Deleted sales invoices appear here and can be restored.'
    },
    # Damage / Settlement (Settlement model). `total_bill` is the value settled
    # (credited), `amount` the cash that changed hands for it now, so Balance
    # below is the part settled on account rather than in cash.
    'sale_settlements' => {
      title: 'Damage / Settlement', record: 'Damage / Settlement',
      paid_field: 'Refunded in cash',
      party: 'Customer', party_all: 'All customers',
      date_range: 'Settled between',
      entry: 'settlement', new_label: 'New damage / settlement',
      total: 'Total settled',
      settled: 'Refunded', settled_hint: 'Cash paid back to customers',
      balance_hint: 'Credited to customer balances',
      adjustments: 'Discount',
      amount_col: 'Refunded',
      # "Add payment": cash refunded to the customer later (DepositsForVoucher).
      deposit: 'payment', deposits_title: 'Later payments', deposits_after: 'the settlement',
      icon: 'fa-house-damage',
      empty_title: 'No damage / settlements yet',
      archived_subtitle: 'Deleted damage / settlements appear here and can be restored.'
    },
    'purchase_settlements' => {
      title: 'Damage / Settlement', record: 'Damage / Settlement',
      paid_field: 'Received in cash',
      party: 'Supplier', party_all: 'All suppliers',
      date_range: 'Settled between',
      entry: 'settlement', new_label: 'New damage / settlement',
      total: 'Total settled',
      settled: 'Received', settled_hint: 'Cash suppliers paid back',
      balance_hint: 'Credited against supplier balances',
      adjustments: 'Discount',
      amount_col: 'Received',
      # "Add payment": cash the supplier pays back later (DepositsForVoucher).
      deposit: 'payment', deposits_title: 'Later payments', deposits_after: 'the settlement',
      icon: 'fa-house-damage',
      empty_title: 'No damage / settlements yet',
      archived_subtitle: 'Deleted damage / settlements appear here and can be restored.'
    }
  }.freeze

  # Where the per-screen partials (form, line row, index tabs) live:
  # v2/zerobase/<table>/partials, unless the controller points a screen at a
  # shared set (@voucher_view_dir — the two Damage / Settlement lists share
  # v2/zerobase/settlements).
  def voucher_partials_dir
    @voucher_view_dir.presence || @table_name
  end

  def voucher_index_labels
    VOUCHER_INDEX_LABELS.fetch(@table_name.to_s, VOUCHER_INDEX_LABELS['purchase_returns'])
  end

  # How each voucher on the page was paid, for the Payments section under its
  # items (purchase_returns/partials/_items_detail): what was paid on the
  # voucher itself, booked on its own ledger row, then each payment made
  # towards it later ("Add Deposit" / "Add payment", VoucherDeposits). Loaded
  # for the whole page in a few queries rather than per row.
  #   { voucher_id => [{ date:, kind:, account:, received_by:, amount:, ledger: }] }
  # `ledger` is the LedgerBook row the payment is on, nil when it is gone (an
  # archived voucher's own row is archived with it).
  def voucher_payment_histories(records)
    records = records.to_a
    return {} if records.empty?

    klass    = records.first.class
    ids      = records.map(&:id)
    # Tenant schemas differ; the schema cache is per connection.
    own_key  = klass.reflect_on_association(:ledger_book)&.foreign_key.to_s
    own_key  = nil unless LedgerBook.connection.schema_cache.columns_hash('ledger_books').key?(own_key)
    own_rows = own_key ? LedgerBook.where(own_key => ids).index_by { |lb| lb[own_key] } : {}
    later    = if klass.respond_to?(:deposits_supported?) && klass.deposits_supported?
                 LedgerBook.where(klass.deposit_key => ids).order(:created_at, :id)
                           .group_by { |lb| lb[klass.deposit_key] }
               else
                 {}
               end
    account_ids = (records.map(&:account_id) + later.values.flatten.map(&:account_id)).compact.uniq
    accounts    = account_ids.any? ? Account.with_deleted.where(id: account_ids).pluck(:id, :title).to_h : {}
    deposit     = voucher_index_labels[:deposit] || 'payment'

    records.to_h do |record|
      rows = []
      if record.amount.to_f.round(2).nonzero?
        rows << { date: record.created_at, kind: "With the #{voucher_index_labels[:entry]}",
                  account: accounts[record.account_id], received_by: nil,
                  amount: record.amount.to_f, ledger: own_rows[record.id] }
      end
      later.fetch(record.id, []).each do |lb|
        rows << { date: lb.created_at, kind: "Later #{deposit}", account: accounts[lb.account_id],
                  received_by: lb.received_by.presence, amount: lb.deposit_amount, ledger: lb }
      end
      [record.id, rows]
    end
  end

  # Sales carry the sale-side line-item panel (rate, amount, profit, GST); the
  # purchase side shows cost price.
  def voucher_sale_side_index?
    @table_name.to_s.start_with?('sale')
  end

  # A voucher's status as a pill, worked out from what is left on it (bill less
  # discount less paid) rather than the stored status: Clear only when nothing
  # is left either way. Owed reads Pending (the legacy list's down arrow),
  # paid over reads Overpaid (its up arrow). The amount is in the title, as
  # the legacy tooltip showed it.
  def voucher_balance_status_pill(balance)
    label, tone, icon, title =
      if balance >= 0.01
        ['Pending', 'danger', 'fa-arrow-down', "Pending #{number_with_delimiter(balance.round(2))}"]
      elsif balance <= -0.01
        ['Overpaid', 'info', 'fa-arrow-up', "Paid over by #{number_with_delimiter((-balance).round(2))}"]
      else
        ['Clear', 'success', 'fa-check', 'Nothing left to settle']
      end
    content_tag(:span, class: "crm-pill crm-pill--#{tone}", title: title) do
      safe_join([content_tag(:i, '', class: "fas #{icon}", 'aria-hidden': true), label], ' ')
    end
  end

  # Whether the voucher form lists stocked products (?product=true, the POS
  # default, as on the legacy screens) or raw items. A saved voucher keeps the
  # mode its lines were entered in, so an Edit link needs no parameter.
  def voucher_product_mode?
    return true if params[:product].present?

    @model_object.present? && @model_object.line_items.any?(&:product_id?)
  end

  # The line's own product/item wins over the voucher's mode, so a saved line
  # always shows the select it was entered with.
  def voucher_line_product?(line)
    return true if line.product_id?
    return false if line.item_id?

    voucher_product_mode?
  end

  # Human label for the quantity unit (Piece, Weight, …) on voucher line rows.
  def voucher_line_quantity_type(line)
    if line.product_id?
      line.product&.quantity_type_title
    elsif line.item_id?
      line.item&.quantity_type_label
    end
  end

  # System types that sell without carrying stock: set_sale lets them pick a
  # product at zero stock (billing_totals.js, the same list as common.js).
  STOCKLESS_SYS_TYPES = %w[batha FastFood Factory SaleMan OilStation].freeze

  # The products a sale line offers. A sale cannot take a product with no
  # stock (set_sale refuses it), so only those in stock are listed, except on
  # the stockless system types. The line's own product always stays, so an
  # edit still shows what was sold once that sale took the last of it. A
  # return lists every product: it takes stock back.
  #
  # With two or more branches, a product in stock in any of the user's
  # branches; the form then shows and allows the voucher's branch's
  # (voucher_branch_stocks, billing_totals.js paintBranchStock).
  def voucher_line_products(line)
    return @products if voucher_lines_stockless?

    if (stocks = voucher_branch_stocks)
      return @products.select do |p|
        p.id == line.product_id || allowed_branch_ids.any? { |id| stocks.dig(p.id, id).to_f.positive? }
      end
    end
    @products.select { |p| p.stock.to_f.positive? || p.id == line.product_id }
  end

  # A return, or a tenant selling without stock: every product is offered.
  def voucher_lines_stockless?
    @table_name.to_s.include?('return') || STOCKLESS_SYS_TYPES.include?(@pos_setting&.sys_type)
  end

  # { product id => { branch id => stock } } of the form's products, with two
  # or more branches (nil otherwise): a sale line's options carry it.
  def voucher_branch_stocks
    return @voucher_branch_stocks if defined?(@voucher_branch_stocks)

    @voucher_branch_stocks = if branches_enabled? && @products.present?
                               BranchStock.breakdowns(Product, @products.map(&:id))
                                          .transform_values { |rows| rows.to_h { |branch, qty| [branch.id, qty] } }
                             end
  end

  # The branch the voucher form opens in: the voucher's, or a new one's
  # default.
  def voucher_form_branch_id
    record = @model_object
    id = record.respond_to?(:branch_id) ? record.branch_id : nil
    id ? Branch.public_id(id) : default_branch_id
  end

  # A product picker's option label: "title ⟶ code", as the products filter
  # shows it, so a code scanned into the dropdown's search finds the product.
  def voucher_product_label(product)
    arrow_label(product.title, product.code)
  end

  # data-serial marks a product tracked by serial number: on a purchase its
  # line opens a Product warranties row and needs one serial per unit
  # (billing_totals.js, trackedSerialsComplete). data-serial-kind="imei" marks
  # a phone (Product#imei?): its box takes IMEIs, checked as such on a
  # purchase, with an optional IMEI 2, serial and EID per unit.
  def voucher_product_options(products = @products)
    products.map do |p|
      data = {}
      data['data-serial'] = true if p.with_serial
      data['data-serial-kind'] = 'imei' if p.with_serial && p.imei?
      [voucher_product_label(p), p.id, data.presence].compact
    end
  end

  # One "Against invoice" option on a Damage / Settlement, carrying its party:
  # settlement_related.js narrows the list to the chosen party and, with no
  # party chosen yet, takes the party from the invoice picked.
  def settlement_invoice_option(invoice)
    ["#{invoice.code_or_number} ⟶ #{invoice.sys_user&.name} · #{number_with_delimiter(invoice.total_bill.to_f.round(2))}",
     invoice.id, { 'data-party' => invoice.sys_user_id }]
  end

  # GST invoice (?with_gst=true, or a voucher saved as one): each line carries
  # a GST % and GST amount, and the voucher posts with_gst.
  def voucher_gst_mode?
    params[:with_gst].present? || @model_object&.with_gst.to_s == 'true'
  end
end
