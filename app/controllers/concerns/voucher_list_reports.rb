# frozen_string_literal: true

require 'csv'

# The legacy voucher list's print-outs, on the split Sales Invoices / Purchases
# lists. Pos::PurchaseSaleDetailsController#index offered them as its "PDF
# List" menu and CSV button:
#
#   quantity_a8 / quantity_a4  quantity, rate and total per product and item
#                              (the legacy sale_submit / purchase_submit)
#   list                       every voucher with its lines, plus a product
#                              summary (submit_pdf_staff_without)
#   bulk                       every voucher's invoice, one after another
#                              (submit_pdf_staff_without_bulk)
#   day_csv                    the vouchers as a spreadsheet (csv)
#   email                      the list and the quantity details, as PDFs, to
#                              the company's report address (email)
#
# Each runs over the list's own filtered result, so it prints exactly what the
# search above the list shows. The legacy screen re-read a few of the filters
# itself and could disagree with its own table. With a Product / Item search,
# the lines are only the searched ones (LineSearch), as on the list: the
# quantity details, the list's lines and product summary, and the CSV's Items
# and Quantity. An invoice (bulk) is the document itself, and prints whole.
#
# Requested as ?list_report=<name> on the index; ?pdf= and ?csv= already belong
# to the generic report exports there.
#
# The sale / purchase returns lists and the two Damage / Settlement lists
# offer only bulk: their Export PDF prints the ticked vouchers' invoices, as
# the sales invoices list does.
module VoucherListReports
  extend ActiveSupport::Concern
  include BrowserMatchedInvoicePdf

  LIST_REPORTS = %w[quantity_a8 quantity_a4 list bulk day_csv email].freeze
  RETURN_LIST_REPORTS = %w[bulk].freeze

  private

  # The reports this list offers.
  def voucher_list_reports
    case @model_name
    when 'Sale', 'Purchase' then LIST_REPORTS
    when 'SaleReturn', 'PurchaseReturn', 'Settlement' then RETURN_LIST_REPORTS
    else []
    end
  end

  # The rows ticked on the list, for an export of just those: the toolbar's
  # Export PDF / Export CSV send ?list_report=bulk|day_csv&ids=1,2,3. Comma-
  # joined rather than q[id_in][], which for a 500-row page made a URL longer
  # than a web server accepts. Only with a report, so a plain list view never
  # narrows on a stray ?ids=.
  def selected_voucher_ids
    return [] unless voucher_list_reports.include?(params[:list_report].to_s)

    @selected_voucher_ids ||= params[:ids].to_s.split(',').map(&:to_i).select(&:positive?).uniq
  end

  # Renders the requested report, if any. True when it did, so the index
  # returns without rendering its page.
  def render_voucher_list_report(filtered)
    report = params[:list_report].to_s
    return false unless voucher_list_reports.include?(report)

    load_voucher_list_report_period
    case report
    when 'quantity_a8', 'quantity_a4' then render_voucher_quantity_report(filtered, report.end_with?('a4') ? 'A4' : 'A8')
    when 'list'    then render_voucher_list_pdf(filtered)
    when 'bulk'    then render_voucher_bulk_invoices(filtered)
    when 'day_csv' then send_voucher_day_csv(filtered)
    when 'email'   then email_voucher_list_report(filtered)
    end
    true
  end

  def load_voucher_list_report_period
    q = params[:q] || {}
    @created_at_gteq = q[:created_at_gteq].presence || 'start'
    @created_at_lteq = q[:created_at_lteq].presence || Date.current.to_s
    # The searched products / items, which the quantity details and the list
    # name under their dates; nil without a line search.
    @line_search_label = voucher_line_search.label
  end

  def voucher_report_lines(filtered)
    voucher_searched_lines(filtered)
  end

  # The sale side reports sale value, the purchase side cost.
  def voucher_report_value_columns
    @model_name == 'Sale' ? %i[total_sale_price sale_price] : %i[total_cost_price cost_price]
  end

  def render_voucher_quantity_report(filtered, page_size)
    load_voucher_quantity_figures(filtered)

    render pdf: "#{@model_name.pluralize} quantity #{@created_at_gteq}-#{@created_at_lteq}",
           template: 'v2/zerobase/purchases/quantity_report', formats: [:pdf],
           layout: 'pdf.html', page_size: page_size,
           margin_top: '0', margin_right: '0', margin_bottom: '0', margin_left: '0',
           encoding: 'UTF-8',
           # The A8 receipt is printed from the browser, as the legacy one was.
           show_as_html: page_size == 'A8' || params[:debug].present?
  end

  def load_voucher_quantity_figures(filtered)
    lines = voucher_report_lines(filtered)
    total_col, rate_col = voucher_report_value_columns

    products = lines.joins(:product)
    @products_count      = products.group('products.title').sum(:quantity)
    @products_sale       = products.group('products.title').sum(total_col)
    @products_sale_price = products.group('products.title').average(rate_col)
    @products_sale_total = products.sum(total_col)

    items = lines.joins(:item)
    @products_count_items      = items.group('items.title').sum(:quantity)
    @products_sale_items       = items.group('items.title').sum(total_col)
    @products_sale_price_items = items.group('items.title').average(rate_col)
    @products_sale_total_items = items.sum(total_col)

    @product_carriage = filtered.reorder(nil).sum(:carriage)
    @product_loading  = filtered.reorder(nil).sum(:loading)
  end

  def render_voucher_list_pdf(filtered)
    load_voucher_list_figures(filtered)

    render pdf: "#{@model_name.pluralize} #{@created_at_gteq}-#{@created_at_lteq}",
           template: 'layouts/index_batha', formats: [:pdf], layout: false,
           page_size: 'A4', margin_top: '0', margin_right: '0', margin_bottom: '0', margin_left: '0',
           encoding: 'UTF-8', footer: { right: '[page] of [topage]' },
           show_as_html: params[:debug].present?
  end

  def load_voucher_list_figures(filtered)
    lines = voucher_report_lines(filtered).joins(:product)
    @purchase_sale_details_pdf = with_searched_lines(filtered.includes(:sys_user))
    @products_group       = lines.group('products.title').sum(:quantity)
    @products_group_count = lines.sum(:quantity)
    @pos_type_batha       = pos_type_batha
  end

  # The legacy list's email button: the list and the quantity details as PDF
  # attachments, to the super admin's report address (or the default inbox the
  # legacy screen fell back to).
  def email_voucher_list_report(filtered)
    load_voucher_list_figures(filtered)
    load_voucher_quantity_figures(filtered)
    list_pdf     = render_to_string(pdf: 'list', template: 'layouts/index_batha', formats: [:pdf], layout: false)
    quantity_pdf = render_to_string(pdf: 'quantity', template: 'v2/zerobase/purchases/quantity_report',
                                    formats: [:pdf], layout: 'pdf.html')

    to      = current_user.superAdmin.email_to.presence || 'info@munshionclick.com'
    subject = "#{@pos_setting&.display_name} - #{@model_name.pluralize} - From #{@created_at_gteq} To #{@created_at_lteq}"
    ReportMailer.send_csv_pdf_email([[nil]],
                                    [[list_pdf, "#{@table_name}_list"], [quantity_pdf, "#{@table_name}_quantity"]],
                                    subject, to, '').deliver_now
    redirect_back fallback_location: v2_route("v2_#{@pos_setting_sys_type_downcase}_#{@table_name}_path"),
                  notice: "The #{@model_name.pluralize.downcase} report was emailed to #{to}."
  end

  # Each voucher's printed invoice, as the single print draws it
  # (v2/zerobase/purchases/bulk_invoices), at its sizes and on its margins
  # (BrowserMatchedInvoicePdf).
  def render_voucher_bulk_invoices(filtered)
    @purchase_sale_details_pdf = filtered.includes(:sys_user, :product_warranties, line_items_assoc)
    @bulk_deposits_enabled = deposits_enabled?
    @qr_svg_base64 = invoice_qr_svg_base64
    @pdf_zoom = BrowserMatchedInvoicePdf::ZOOM unless params[:debug].present?

    render pdf: "#{@model_name.titleize.pluralize} invoices #{@created_at_gteq}-#{@created_at_lteq}",
           template: 'v2/zerobase/purchases/bulk_invoices', formats: [:pdf], layout: false,
           page_size: 'A4',
           margin: browser_matched_pdf_margins('A4'),
           encoding: 'UTF-8',
           show_as_html: params[:debug].present?
  end

  # Pos::PurchaseSaleDetailsController#csv_file_of_sale_day, over the split
  # vouchers. A housing scheme lists the plot and the ledger balance in place
  # of the quantity, as it did there. With a Product / Item search, Items and
  # Quantity are the searched lines' (and say so).
  def send_voucher_day_csv(filtered)
    housing = pos_setting_sys_type == 'HousingScheme'
    items   = voucher_line_search.any? ? 'Searched items' : 'Items'
    headers = if housing
                ['#', 'Customer', items, 'Plot', 'Total Bill', 'Discount', 'Paid', 'Remaining', 'Status', 'Created_at', 'Updated_at', 'EDate/Bill/PO', 'Comment']
              else
                ['#', 'Customer', items, voucher_line_search.any? ? 'Searched quantity' : 'Quantity',
                 'Total Bill', 'Discount', 'Paid', 'Remaining', 'Created_at', 'Updated_at', 'EDate/Bill/PO', 'Comment']
              end
    total_quantity = 0.0

    rows = with_searched_lines(filtered.includes(:sys_user, :staff)).map do |v|
      quantity = v.line_items.sum { |line| line.quantity.to_f }.round(2)
      total_quantity += quantity
      common = [v.code_or_list_number, v.sys_user&.name, v.line_items.size]
      money  = [v.total_bill.to_f.round(2), v.discount_price.to_f.round(2), v.amount.to_f.round(2)]
      stamps = [v.created_at&.strftime('%d%b%y, %I:%M'), v.updated_at&.strftime('%d%b%y, %I:%M'), v.bill_no,
                "#{v.staff_full_name} | #{v.comment}#{v.with_gst.to_s == 'true' ? 'GST' : ''}"]
      if housing
        balance = v.ledger_book&.balance.to_f.round(2)
        plot    = v.order&.order_items&.first&.product&.title
        common + [plot] + money + [balance, balance != 0 ? "Pending: #{balance}" : v.status] + stamps
      else
        remaining = (money[0] - money[1] - money[2]).round(2)
        common + [quantity] + money + [remaining] + stamps
      end
    end

    csv = CSV.generate(headers: true) do |out|
      out << headers
      rows.each { |row| out << row }
      out << ['', '', '', 'Total Quantity', 'Total Bill', 'Total Paid', 'Total Discount', 'Pending', '', '', 'Profit', '']
      out << ['', '', '', total_quantity.round(2), @total_bil.to_f.round(2), @total_am.to_f.round(2), @total_dis.to_f.round(2),
              (@total_bil.to_f - @total_am.to_f - @total_dis.to_f).round(2), '', '', @total_profit.to_f.round(2), '']
    end
    send_data csv, filename: "#{@table_name}-#{Date.current}.csv", disposition: :attachment
  end
end
