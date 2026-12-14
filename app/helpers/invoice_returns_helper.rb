# frozen_string_literal: true

# A sale / purchase as its printed PDF lists it once goods came back
# (v2/zerobase/purchases/partials/_invoice_document): the lines still sold,
# and the returned lines apart, so returned goods no longer print as sold.
#
# Returned lines are the invoice's own return lines (purchase_sale_type
# Return_type, an exchange) and the lines of the live returns made from it
# (sale_returns.sale_id / purchase_returns.purchase_id). A return's quantity
# is taken off the invoice's lines of the same product (or item), first line
# first, at the invoice's price; a line all of which came back is left out.
# Its serials leave the sold line and print under the returned one.
#
#   r = invoice_returns(sale, line_value: ->(item) { item.total_sale_price.to_f })
#   r.sold      # => [#<Line item=<SaleItem 96> quantity=70.0 value=8750.0 ...>, ...]
#   r.returned  # => [#<Line item=<SaleReturnItem> quantity=50.0 source=<SaleReturn 56> ...>]
module InvoiceReturnsHelper
  # One printed line. quantity, value (before GST) and gst_amount are what it
  # prints; a sold line's are what is left of it after its returns. source: the
  # return a returned line is on, nil for the invoice's own lines.
  Line = Struct.new(:item, :quantity, :value, :gst_amount, :source, :serials, keyword_init: true)

  # returns_value: what the returns made from the invoice credited the party
  #                with (their ledger bill), so the invoice's bill less it is
  #                what still stands.
  # refunded:      what those returns paid back with them (their Paid).
  Returns = Struct.new(:sold, :returned, :returns_value, :refunded, keyword_init: true) do
    def any?
      returned.any?
    end
  end

  # The returns that can be made from each invoice, and the column naming it.
  INVOICE_RETURNS = { 'Sale' => %w[SaleReturn sale_id], 'Purchase' => %w[PurchaseReturn purchase_id] }.freeze

  # nil for anything but a Sale or a Purchase: a return, an order or a
  # settlement prints its lines as they are. line_value: a line's value before
  # GST, as the invoice prints it.
  def invoice_returns(doc, line_value:)
    returns = invoice_returns_made_from(doc)
    return unless returns

    back = Hash.new(0.0)
    returned_serials = Hash.new { |h, k| h[k] = [] }
    linked = returns.flat_map do |ret|
      ret_serials = invoice_serials(ret.product_warranties)
      ret_serials.each { |product_id, list| returned_serials[product_id].concat(list) }
      ret.line_items.select { |item| item.quantity.to_f > ReturnLimit::EPSILON }.map do |item|
        key = ReturnLimit.key_of(item)
        back[key] += item.quantity.to_f if key
        Line.new(item: item, quantity: item.quantity.to_f, value: line_value.(item), gst_amount: item.gst_amount.to_f,
                 source: ret, serials: ret_serials.delete(item.product_id) || [])
      end
    end

    serials = invoice_serials(doc.product_warranties)
    sold = []
    exchange = []
    doc.line_items.each do |item|
      line_serials = serials.delete(item.product_id) || []
      quantity = item.quantity.to_f
      if item.purchase_sale_type.to_s == 'Return_type'
        exchange << Line.new(item: item, quantity: quantity, value: line_value.(item), gst_amount: item.gst_amount.to_f,
                             serials: line_serials)
        next
      end

      key = ReturnLimit.key_of(item)
      taken = key && quantity.positive? ? [back[key], quantity].min : 0
      back[key] -= taken if taken.positive?
      left = quantity - taken
      next if taken > ReturnLimit::EPSILON && left <= ReturnLimit::EPSILON

      share = taken.positive? ? left / quantity : 1
      sold << Line.new(item: item, quantity: left, value: line_value.(item) * share,
                       gst_amount: item.gst_amount.to_f * share,
                       serials: unreturned_serials(line_serials, returned_serials[item.product_id]))
    end

    Returns.new(sold: sold, returned: exchange + linked,
                returns_value: returns.sum(&:ledger_bill), refunded: returns.sum { |ret| ret.amount.to_f })
  end

  # { product_id => [serial, ...] } of a voucher's warranty rows, one serial a
  # line of each row's text.
  # A phone prints with its other numbers: "IMEI1 / IMEI2 · S/N X · EID Y",
  # each part only when entered. They are read from its serial rows
  # (serial_numbers, kept by WarrantySerials), so a sale prints what was
  # entered on the purchase.
  def invoice_serials(warranties)
    warranties = warranties.to_a
    numbers = invoice_phone_numbers(warranties)
    serials = Hash.new { |h, k| h[k] = [] }
    warranties.each do |w|
      lines = w.serial.to_s.split(/\r?\n/).map(&:strip).reject(&:blank?)
      serials[w.product_id].concat(lines.map { |s| invoice_phone_line(s, numbers[[w.id, s.upcase]]) })
    end
    serials
  end

  # "Serials" or "IMEI", for the line of numbers under an invoice line.
  def invoice_serials_label(product)
    product&.imei? ? 'IMEI' : 'Serials'
  end

  private

  # +sold+ less +returned+, compared on the unit's own number: a phone prints
  # with its other numbers after it, and only IMEI 1 identifies it.
  def unreturned_serials(sold, returned)
    back = returned.map { |s| invoice_unit_number(s) }.to_set
    sold.reject { |s| back.include?(invoice_unit_number(s)) }
  end

  def invoice_unit_number(printed)
    printed.to_s.split(%r{ [/·] }, 2).first.to_s.upcase
  end

  # "IMEI1 / IMEI2 · S/N X · EID Y" from a phone's +fields+ ({ column => value }).
  def invoice_phone_line(first, fields)
    return first if fields.blank?

    line = fields['imei_2'].present? ? "#{first} / #{fields['imei_2']}" : first.dup
    line << " · S/N #{fields['device_serial']}" if fields['device_serial'].present?
    line << " · EID #{fields['eid']}" if fields['eid'].present?
    line
  end

  # { [warranty_id, TITLE] => { column => value } } for these warranty rows;
  # {} when the tenant has none of the columns or no row carries a number.
  def invoice_phone_numbers(warranties)
    ids = warranties.filter_map(&:id)
    cols = Imei.columns
    return {} if ids.empty? || cols.empty?

    SerialNumber.where(product_warranty_id: ids)
                .pluck(:product_warranty_id, :title, *cols)
                .each_with_object({}) do |(wid, title, *values), out|
                  fields = cols.zip(values).select { |_, v| v.present? }.to_h
                  out[[wid, title.to_s.upcase]] = fields if fields.any?
                end
  end

  # The live returns made from +doc+, oldest first; nil when +doc+ is not an
  # invoice that takes returns. A tenant whose returns table has no link
  # column has none.
  def invoice_returns_made_from(doc)
    klass_name, column = INVOICE_RETURNS[doc.class.name]
    return unless klass_name

    klass = klass_name.constantize
    return [] unless doc.persisted? && klass.table_exists? && klass.column_names.include?(column)

    klass.where(column => doc.id)
         .includes(:product_warranties, "#{klass.name.underscore}_items": %i[product item])
         .order(:created_at, :id).to_a
  end
end
