# frozen_string_literal: true

# What the voucher lists' Summary CSV prints beyond the voucher's own columns
# and its party's (VoucherListExport#voucher_csv_columns), each read by name
# by CsvExportService: sales invoices, purchases, sale returns and purchase
# returns. The lines and the deposits come preloaded, so they are read
# through their associations rather than queried.
module VoucherListColumns
  extend ActiveSupport::Concern

  # "3#54": the day's running number, then the record, as the list shows it.
  def list_number
    "#{voucher_id}##{id}"
  end

  # The invoice a return (a damage / settlement) was made from, by its code
  # else its number ("#54397"), as the returns list shows it; nil on an invoice,
  # and on one made without one.
  def list_invoice_no
    id, source = case self
                 when SaleReturn then [sale_id, sale]
                 when PurchaseReturn then [purchase_id, purchase]
                 when Settlement then sale? ? [sale_id, sale] : [purchase_id, purchase]
                 end
    source&.code.presence || ("##{id}" if id)
  end

  # With a Product / Item search on the list, the searched lines' count and
  # quantity, selected with the voucher (LineSearch#with_line_figures).
  def list_item_count
    return self[:searched_line_count].to_i if has_attribute?(:searched_line_count)

    line_items.to_a.size
  end

  def list_quantity
    return list_figure(self[:searched_quantity].to_f) if has_attribute?(:searched_quantity)

    list_figure(line_items.to_a.sum { |line| line.quantity.to_f })
  end

  # The lines' GST, which the bill of a GST voucher includes.
  def list_gst
    list_figure(line_items.to_a.sum { |line| line.gst_amount.to_f })
  end

  def list_bill
    list_figure(total_bill)
  end

  def list_discount
    list_figure(discount_price)
  end

  # The voucher's own payment and those made after it, as the list's Paid.
  def list_paid
    list_figure(amount.to_f + list_deposits)
  end

  # Bill less discount less paid, as the list's Remaining.
  def list_remaining
    list_figure(total_bill.to_f - discount_price.to_f - amount.to_f - list_deposits)
  end

  def list_date
    created_at&.strftime('%d-%b-%Y %I:%M %p')
  end

  private

  # A tenant whose ledger_books has no deposit column yet (the migration is
  # per tenant) has none.
  def list_deposits
    self.class.deposits_supported? ? deposit_ledger_books.to_a.sum(&:deposit_amount) : 0.0
  end

  # 2 rather than 2.0; 2.5 stays.
  def list_figure(number)
    value = number.to_f.round(2)
    value == value.to_i ? value.to_i : value
  end
end
