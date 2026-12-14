module LedgerBooksHelper
  # The Download report menu of the ledger, staff ledger and payments lists:
  # each report, plus the Opening Balance PDF layout (?pdf_layout=
  # opening_balance). Batha shops (sys_type batha, whose Opening Balance PDF
  # prices sale lines per 1000) get it on every report, "Default Ledger Book
  # Report — Opening Balance" and so on; every other shop gets one "Opening
  # Balance" row, on the menu's first report (v2/zerobase/shared/_crm_toolbar).
  # PDF only: the layout doesn't change the CSV, so its CSV was the plain one.
  def ledger_report_variants
    [
      { label: nil, params: {} },
      { label: 'Opening Balance', params: { pdf_layout: 'opening_balance' },
        once: pos_setting_sys_type != 'batha', pdf_only: true }
    ]
  end

  # Where Edit takes a ledger entry, as the v1 ledger did: the voucher that
  # raised it (sale, purchase, a return, a settlement) opens its own form, else
  # the order's; nil for a manual entry, which keeps the ledger form. Editing
  # the posting itself left it out of step with the document it came from.
  # An order's product mode and GST go along, as on the order list's Edit.
  def ledger_entry_source_edit_path(ledger_book)
    if ledger_book.voucher.present?
      edit_voucher_record_path(ledger_book.voucher)
    elsif (order = ledger_book.order).present?
      opts = order.order_items.first&.product.present? ? { product: true } : {}
      opts[:with_gst] = true if opts[:product] && order.with_gst == 'true'
      edit_order_record_path(order, **opts)
    end
  end

	def sort_logs_data
    created_by_ids = current_user.created_by_ids_list_to_view
    @all_users = User.where('company_type=? or created_by_id=?', current_user.company_type, created_by_ids).pluck(:id, :name)
    @sorted_data = []
    @q.result.limit(5000).each do |d|
      @sorted_data << {
												event: d.event,
												created_at: d.created_at,
												id: d.item ? d&.item&.id : d&.changeset['ledger_book_id']&.compact&.first.to_i,
												user: @all_users[d&.whodunnit.to_i],
												debit_1: d&.changeset&.try(:[], 'debit')&.first.to_i,
												debit_2: d&.changeset&.try(:[], 'debit')&.last.to_i,
												credit_1: d&.changeset&.try(:[], 'credit')&.first.to_i,
												credit_2: d&.changeset&.try(:[], 'credit')&.last.to_i,
                        summary_1: d&.changeset&.try(:[], 'comment')&.first,
												summary_2: d&.changeset&.try(:[], 'comment')&.last
                       }
    end
  end
end
