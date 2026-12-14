# A printed invoice comes out of two engines: the browser (Save with Print,
# the page that opens the print dialog) and wkhtmltopdf (the record's Print
# invoice, an edited order's Save with Print, the lists' Export PDF of ticked
# invoices). This makes wkhtmltopdf's page look like the browser's.
#
# Used by VoucherPersistence#render_voucher_invoice (sales, purchases, their
# returns, settlements), VoucherListReports#render_voucher_bulk_invoices and
# Pos::OrdersController#render_order_invoice (sale and purchase orders).
module BrowserMatchedInvoicePdf
  extend ActiveSupport::Concern

  # wkhtmltopdf (the Ubuntu package, unpatched Qt, on the servers) prints one
  # CSS px as 0.576pt whatever the page size or margins; a browser prints it as
  # 0.75pt, so the PDF came out at 77% of the browser's page. --zoom, --dpi and
  # --disable-smart-shrinking do nothing on that build; a CSS zoom on the page
  # does. A controller sets @pdf_zoom to it and
  # v2/zerobase/purchases/partials/_invoice_styles writes the zoom.
  ZOOM = 1.3

  # Chrome prints a page that sets no @page margin with 1 cm on every side.
  # wkhtmltopdf took the PosSetting margins, 0 unless the company set them, so
  # the PDF ran to the paper's edge while Save with Print had a white frame.
  DEFAULT_MARGIN_MM = 10

  # Receipt and card sizes keep their PosSetting margins: a 1 cm frame would
  # eat a third of the paper, and a receipt printer's margins in the browser
  # are its own, not 1 cm.
  SMALL_PAPER = /\A(A([6-9]|10)|B([6-9]|10))\z/i

  private

  # wkhtmltopdf's page margins (mm) for an invoice: the company's PosSetting
  # margins when it set any, else the browser's 1 cm.
  def browser_matched_pdf_margins(page_size = 'A4')
    set = %i[top bottom left right].index_with { |side| @pos_setting&.public_send("pdf_margin_#{side}").to_f }
    return set if set.values.any?(&:positive?) || page_size.to_s.strip.match?(SMALL_PAPER)

    set.transform_values { DEFAULT_MARGIN_MM }
  end
end
