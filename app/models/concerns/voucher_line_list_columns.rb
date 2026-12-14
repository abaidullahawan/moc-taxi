# frozen_string_literal: true

# The voucher lists' detailed CSV, one row per line
# (VoucherListExport#voucher_line_csv_columns), each read by name by
# CsvExportService: sales invoices, purchases, sale returns and purchase
# returns. The voucher, its party and the product come preloaded.
#
# Rate and amount are the sale price on the sale side and the cost price on
# the purchase side, as the list's items panel shows them. The amount is
# before GST; the line's total adds its GST, as the voucher's bill does. A
# return line on an invoice comes off its bill, so its quantity and figures
# are negative and the column sums match the vouchers' bills. On a return
# every line is a return line and makes up its bill, so they stay positive.
module VoucherLineListColumns
  extend ActiveSupport::Concern

  def list_number
    voucher&.list_number
  end

  def list_code
    voucher&.code
  end

  def list_date
    voucher&.list_date
  end

  def list_party
    voucher&.sys_user&.name
  end

  def list_phone
    voucher&.sys_user&.contact&.phone_with_comma
  end

  def list_invoice_no
    voucher&.list_invoice_no
  end

  def list_product
    product&.title.presence || item&.title.presence || '—'
  end

  def list_type
    return 'Return' if Return_type? || list_on_return?

    list_sale_side? ? 'Sale' : 'Purchase'
  end

  def list_quantity
    list_figure(quantity.to_f * list_sign)
  end

  def list_rate
    list_figure(list_sale_side? ? sale_price : cost_price)
  end

  def list_amount
    list_figure(list_line_amount * list_sign)
  end

  def list_gst_percent
    list_figure(gst)
  end

  def list_gst
    list_figure(gst_amount.to_f * list_sign)
  end

  def list_total
    list_figure((list_line_amount + gst_amount.to_f) * list_sign)
  end

  private

  def list_sale_side?
    is_a?(SaleItem) || is_a?(SaleReturnItem)
  end

  def list_on_return?
    is_a?(SaleReturnItem) || is_a?(PurchaseReturnItem)
  end

  def list_line_amount
    (list_sale_side? ? total_sale_price : total_cost_price).to_f
  end

  def list_sign
    Return_type? && !list_on_return? ? -1 : 1
  end

  # 2 rather than 2.0; 2.5 stays.
  def list_figure(number)
    value = number.to_f.round(2)
    value == value.to_i ? value.to_i : value
  end
end
