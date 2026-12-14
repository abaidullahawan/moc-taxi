# frozen_string_literal: true

# Helpers for the Max Amount approval queue.
#
# These exist to keep three pieces of awkward logic out of the view, all of
# which the previous version inlined:
#
#   * the created/updated stamp, repeated in three slightly different formats
#   * the receipt id, previously an if/elsif/else whose three arms differed only
#     in which association supplied the same value — and which printed the raw
#     Array alongside the id ("12[45, 46]")
#   * the document breakdown, previously ~50 lines of nested ERB inside a single
#     table cell
module MaxPermitsHelper
  # "10 Sep 26, 14:05", plus an "edited" line when the row was touched later.
  #
  # The old view compared strftime STRINGS to decide whether to show the update
  # time, using a different format per table — "%d%b%y" in one place and
  # "%d%b%y, %I:%M" in another — so the same row could count as edited in one
  # tab and not in another. Compares the timestamps themselves.
  def max_permit_stamp(record)
    created = record.created_at
    return "—" if created.blank?

    out = tag.span(created.strftime("%d %b %y, %H:%M"))
    updated = record.updated_at
    if updated.present? && (updated - created).abs > 60
      out += tag.span("edited #{updated.strftime('%d %b %y, %H:%M')}",
                      class: "crm-note-line")
    end
    out
  end

  # The payment this ledger entry should link through to.
  #
  # A LedgerBook reaches its receipt through whichever of these is present, in
  # this order — the same precedence the old view expressed as three branches.
  # Returns nil when there is no payment to link to, so the view can render a
  # plain id rather than a link to nothing (the old code called .last on an
  # empty array and linked to `q[id_eq]=`, i.e. an unfiltered payment list).
  def max_permit_receipt_id(book)
    source = book.voucher.presence || book.order.presence || book
    source.payment_ids.last
  rescue StandardError
    nil
  end

  # One display line per item on the order or invoice behind this ledger entry.
  #
  # Returns [] when there is nothing attached, so the view can skip the
  # disclosure entirely.
  #
  # #order_items_names_and_quantity and #purchase_sale_items_names_and_quantity
  # return the integer 0 (not an empty array) when there are no items, which is
  # why each branch guards on that before iterating.
  def max_permit_reference_lines(book)
    if book.order.present?
      rows = book.order.order_items_names_and_quantity
      return [] if rows.blank? || rows == 0

      housing = pos_setting_sys_type.to_s == "HousingScheme"
      lines = rows.map { |r| max_permit_item_line(r, housing: housing, book: book) }
      lines << "Total: #{crm_amount(book.order.total_bill.to_f)}"
      lines
    elsif book.voucher.present?
      psd  = book.voucher
      rows = psd.purchase_sale_items_names_and_quantity
      lines = []
      lines << "PO ##{psd.bill_no}" if psd.bill_no.present?
      lines << "Note: #{psd.comment}" if psd.comment.present?
      if rows.present? && rows != 0
        rows.each do |r|
          lines << "#{[r[8], r.first].compact_blank.join(' — ')} · Qty #{r.second}"
        end
      end
      if psd.with_gst.present?
        lines << "GST: #{crm_amount(psd.line_items.sum(:gst_amount).to_f)}"
      end
      lines
    else
      []
    end
  rescue StandardError
    []
  end

  private

  def max_permit_item_line(row, housing:, book:)
    name = if housing
             sqft = book.order&.order_items&.first&.square_feet
             "#{row[8]} M #{sqft} Sq.Ft #{row.first}"
           else
             [row[8], row.first].compact_blank.join("-")
           end
    "#{name} · Qty #{row.second} · Rate #{crm_amount(row.third.to_f)} " \
      "· Total #{crm_amount(row.fourth.to_f)}"
  end
end
