# frozen_string_literal: true

# The voucher lists' Download report (?pdf=index / ?csv=index): sales
# invoices, purchases, sale returns and purchase returns. Over the ticked rows
# or else the filtered list:
#
#   Summary   one row per voucher: the party and their phone, the invoice a
#             return was made from, items, quantity, total bill (with the GST
#             in it), discount, paid (with the payments made after the
#             voucher) and remaining, as the list
#   Detailed  (?detailed=1) each voucher's lines: product, quantity, rate,
#             amount, GST % and GST, and the total with GST. On the invoice
#             lists the PDF is each product's totals alone, sold (or
#             purchased) and, when any came back, returned: the invoices' own
#             return lines and the lines of the live returns made from them.
#             On the returns lists it groups the lines under their voucher and
#             ends with each product's totals. The CSV is one row per line
#
# With a Product / Item search on the list, the lines are only the searched
# ones (LineSearch), as on the list: Summary's Items and Quantity, Detailed's
# lines and product totals. The vouchers' own figures (total bill, GST in it,
# discount, paid) stay whole. The PDF templates filter the lines themselves,
# from the search's keys in extras, since a long list's rows are read by the
# job; the CSVs narrow in SQL, which the job re-runs.
#
# The code owns these columns on every tenant. The seeded pdf_templates /
# csv_templates rows for sales invoices and purchases were written for the
# Taxi tenant: Company printed the party's id, and Customer, Cell No and
# Reference read Taxi-only columns, blank on every other tenant. The returns
# lists had no seeded rows, and pos_munshion's own (July 2026, for the legacy
# returns) printed no products. A tenant row's page settings (orientation,
# header, footer) still apply; its content does not.
module VoucherListExport
  extend ActiveSupport::Concern

  SUMMARY_PDF_TEMPLATE  = Rails.root.join('app/views/v2/zerobase/purchases/pdf/_index_export.html.erb')
  DETAILED_PDF_TEMPLATE = Rails.root.join('app/views/v2/zerobase/purchases/pdf/_index_detailed_export.html.erb')

  # product_id / item_id: what LineSearch matches a line by in the templates.
  LINE_PDF_FIELDS = %i[product_id item_id quantity sale_price total_sale_price cost_price total_cost_price gst
                       gst_amount purchase_sale_type].freeze

  private

  def detailed_voucher_export?
    params[:detailed].present?
  end

  def sale_side_export?
    %w[Sale SaleReturn].include?(@model_name)
  end

  # The column a return names its invoice by (sale_returns.sale_id,
  # purchase_returns.purchase_id); nil on the invoice lists.
  def export_source_key
    return unless %w[SaleReturn PurchaseReturn].include?(@model_name)

    sale_side_export? ? 'sale_id' : 'purchase_id'
  end

  # The invoice a return names, read for its code in the Invoice no column.
  def export_source_association
    export_source_key&.delete_suffix('_id')&.to_sym
  end

  def voucher_code_csv_columns(field)
    @model_name.constantize.codes_in_use? ? { field => 'Code' } : {}
  end

  def download_voucher_list_pdf
    lines = line_items_assoc
    @pdf_export_as_json_options = {
      methods: (%i[list_invoice_no] if export_source_key),
      include: {
        sys_user: { only: %i[id name], include: { contact: { only: %i[address], methods: %i[phone_with_comma] } } },
        lines => { only: LINE_PDF_FIELDS, include: { product: { only: %i[title item_type_id] }, item: { only: %i[title] } } }
      }
    }.compact
    @pdf_export_preload = [{ sys_user: :contact }, { lines => %i[product item] }, export_source_association].compact
    # 'period' and 'ticked' are for the head (partials/_report_head): the
    # search's dates, and whether the export is of ticked rows. 'line_query'
    # is the list's Product / Item search, which the templates keep each
    # voucher's lines to, and 'line_search' names it in the head.
    @pdf_export_extras  = { 'deposits' => voucher_deposit_totals,
                            'period' => [params.dig(:q, :created_at_gteq), params.dig(:q, :created_at_lteq)],
                            'ticked' => ExportSelection.ids(params).any?,
                            'line_query' => voucher_line_search.line_query,
                            'line_search' => voucher_line_search.label,
                            'returned' => voucher_returned_lines }

    template = detailed_voucher_export? ? DETAILED_PDF_TEMPLATE : SUMMARY_PDF_TEMPLATE
    download_pdf_file(table_name: @table_name, method_name: 'index', controller_name: "#{@table_name}_controller",
                      template: "#{voucher_pdf_locals(lines)}\n#{File.read(template)}")
  end

  # What one voucher is called in the exports' heads ("12 invoices").
  def voucher_export_noun
    if export_source_key then 'return'
    elsif sale_side_export? then 'invoice'
    else 'purchase'
    end
  end

  def voucher_export_title
    @table_name.titleize
  end

  # What the templates read besides data and extras: the side, the lines'
  # key in data, the heading, what one voucher is called, and the invoice
  # column of a return.
  def voucher_pdf_locals(lines)
    "<% sale = #{sale_side_export?}; lines_key = #{lines.to_s.inspect}; title = #{voucher_export_title.inspect}; " \
      "noun = #{voucher_export_noun.inspect}; source_key = #{export_source_key.inspect} %>"
  end

  def download_voucher_list_csv
    if detailed_voucher_export?
      download_csv_file(table_name: @table_name, method_name: 'index', controller_name: "#{@table_name}_controller",
                        header: voucher_line_csv_columns, records: voucher_export_lines)
    else
      @csv_export_preload = [{ sys_user: :contact }, { line_items_assoc => %i[product item] },
                             (:deposit_ledger_books if deposits_enabled?), export_source_association].compact
      download_csv_file(table_name: @table_name, method_name: 'index', controller_name: "#{@table_name}_controller",
                        header: voucher_csv_columns, records: voucher_summary_csv_records)
    end
  end

  # A Product / Item search's Summary CSV: the vouchers with their searched
  # lines' count and quantity as columns (LineSearch#with_line_figures), which
  # Items and Quantity read (VoucherListColumns). Narrowed and preloaded here,
  # as CsvExportService does neither to records it is given. nil otherwise:
  # the export reads @q as before.
  def voucher_summary_csv_records
    return unless voucher_line_search.any?

    voucher_line_search.with_line_figures(ExportSelection.narrow(@q.result, params)).preload(@csv_export_preload)
  end

  # The list_* fields are VoucherListColumns.
  def voucher_csv_columns
    {
      'list_number'                       => '#',
      **voucher_code_csv_columns('code'),
      'sys_user.name'                     => sale_side_export? ? 'Customer' : 'Supplier',
      'sys_user.contact.phone_with_comma' => 'Phone',
      **(export_source_key ? { 'list_invoice_no' => 'Invoice no' } : {}),
      'list_item_count'                   => voucher_line_search.any? ? 'Searched items' : 'Items',
      'list_quantity'                     => voucher_line_search.any? ? 'Searched quantity' : 'Quantity',
      'list_bill'                         => 'Total bill',
      'list_gst'                          => 'GST',
      'list_discount'                     => 'Discount',
      'list_paid'                         => 'Paid',
      'list_remaining'                    => 'Remaining',
      'list_date'                         => 'Date',
      'bill_no'                           => 'EDate/Bill/PO',
      'comment'                           => 'Comment'
    }
  end

  # The list_* fields are VoucherLineListColumns.
  def voucher_line_csv_columns
    {
      'list_number'      => '#',
      **voucher_code_csv_columns('list_code'),
      'list_date'        => 'Date',
      'list_party'       => sale_side_export? ? 'Customer' : 'Supplier',
      'list_phone'       => 'Phone',
      **(export_source_key ? { 'list_invoice_no' => 'Invoice no' } : {}),
      'list_product'     => 'Product',
      'list_type'        => 'Type',
      'list_quantity'    => 'Quantity',
      'list_rate'        => 'Rate',
      'list_amount'      => 'Amount',
      'list_gst_percent' => 'GST %',
      'list_gst'         => 'GST',
      'list_total'       => 'Total incl. GST'
    }
  end

  # The exported vouchers' lines: newest voucher first, as the list sorts, and
  # each voucher's lines in the order they were entered. Only the searched
  # ones with a Product / Item search.
  def voucher_export_lines
    model      = @model_name.constantize
    reflection = model.reflect_on_association(line_items_assoc)
    voucher    = @model_name.underscore.to_sym
    vouchers   = ExportSelection.narrow(@q.result, params).reorder(nil).select(:id)

    voucher_line_search.narrow_lines(reflection.klass.joins(voucher).where(reflection.foreign_key => vouchers))
              .order(Arel.sql("#{model.quoted_table_name}.created_at DESC, #{model.quoted_table_name}.id DESC, " \
                              "#{reflection.klass.quoted_table_name}.id"))
              .preload({ voucher => [{ sys_user: :contact }, export_source_association].compact }, :product, :item)
  end

  # The lines of the live returns made from the exported invoices, for the
  # Detailed PDF's Returned products: [{ 'name', 'quantity', 'amount', 'gst',
  # 'gst_percent' }], amount before GST at the return's own price, as the
  # returns list shows it. Only the searched lines with a Product / Item
  # search. [] on the returns lists, for the Summary, and on a tenant whose
  # returns table has no link to its invoice.
  def voucher_returned_lines
    return [] unless detailed_voucher_export? && !export_source_key

    return_name, column = InvoiceReturnsHelper::INVOICE_RETURNS[@model_name]
    return [] unless return_name

    klass = return_name.constantize
    return [] unless klass.table_exists? && klass.column_names.include?(column)

    reflection = klass.reflect_on_association(:"#{return_name.underscore}_items")
    invoices   = ExportSelection.narrow(@q.result, params).reorder(nil).select(:id)
    amount_key = sale_side_export? ? :total_sale_price : :total_cost_price
    voucher_line_search.narrow_lines(reflection.klass.where(reflection.foreign_key => klass.where(column => invoices).select(:id)))
                       .preload(:product, :item)
                       .map do |line|
                         { 'name' => line.product&.title.presence || line.item&.title.presence || '—',
                           'quantity' => line.quantity.to_f, 'amount' => line.public_send(amount_key).to_f,
                           'gst' => line.gst_amount.to_f, 'gst_percent' => line.gst.to_f }
                       end
  end

  # { voucher id => paid after it } over the exported vouchers, for the PDF's
  # Paid and Remaining. One query.
  def voucher_deposit_totals
    return {} unless deposits_enabled?

    deposit_model.deposit_totals_for(ExportSelection.narrow(@q.result, params).reorder(nil).select(:id))
  end
end
