module ProductWarrantiesHelper
  WARRANTY_STATUS_TONES = { 'in_stock' => 'ok', 'sold' => 'info', 'returned' => 'warn', 'damaged' => 'danger',
                            'written_off' => 'muted' }.freeze

  # The list of a side (Warranties In / Warranties Out).
  def warranty_list_path(side, **query)
    side.to_s == 'sale' ? sale_warranties_path(query) : purchase_warranties_path(query)
  end

  # One voucher's serials for a product (a product_warranties row), on its side.
  def warranty_record_path(side, warranty)
    side.to_s == 'sale' ? sale_warranty_path(warranty) : purchase_warranty_path(warranty)
  end

  def new_warranty_path(side, **query)
    side.to_s == 'sale' ? new_sale_warranty_path(query) : new_purchase_warranty_path(query)
  end

  def edit_warranty_path(side, warranty)
    side.to_s == 'sale' ? edit_sale_warranty_path(warranty) : edit_purchase_warranty_path(warranty)
  end

  def warranty_other_side(side)
    side.to_s == 'sale' ? 'purchase' : 'sale'
  end

  # The page a serial_numbers row is listed on, by the way it moved: 'sale'
  # (Warranties Out) for out, 'purchase' (Warranties In) for in.
  def warranty_page_of(row)
    row.movement == 'out' ? 'sale' : 'purchase'
  end

  # The standing a row's serial needs to go back on a return of its voucher:
  # a purchase still in stock (to the supplier), a sale still with the
  # customer (from them). Only bought / sold rows have either.
  WARRANTY_RETURNABLE_STATUS = { 'purchase' => 'in_stock', 'sale' => 'sold' }.freeze

  # Whether the row offers "Create return of this serial": its voucher is a
  # live purchase or sale, and the serial still has that standing.
  def warranty_returnable?(row, side, voucher)
    (voucher.is_a?(Purchase) || voucher.is_a?(Sale)) && row.status.present? &&
      WARRANTY_RETURNABLE_STATUS[side.to_s] == row.status
  end

  # Why a bought / sold row offers no return, shown in its place in the menu:
  # a purchase return takes only a serial still in stock, so a sold one has to
  # come back from the customer (a sale return) first.
  WARRANTY_RETURN_BLOCKED = {
    'purchase' => { 'sold' => 'Sold: return it from the customer first',
                    'returned' => 'Already returned to the supplier',
                    'damaged' => 'Written off as damaged',
                    'written_off' => 'Written off at a stock-take' },
    'sale' => { 'returned' => 'Already returned by the customer',
                'damaged' => 'Taken back as damaged' }
  }.freeze

  def warranty_return_blocked(row, side, voucher)
    return unless voucher.is_a?(Purchase) || voucher.is_a?(Sale)

    WARRANTY_RETURN_BLOCKED.fetch(side.to_s, {})[row.status]
  end

  # The Records menu's "Create return of this serial": a link while the
  # serial can go back, else a greyed row saying why; nothing for a user who
  # may not create that side's returns (can_create) or a row with no return.
  def warranty_return_menu_item(row, side, voucher, can_create)
    return unless can_create

    icon = content_tag(:i, '', class: 'fas fa-rotate-left', 'aria-hidden': 'true')
    if warranty_returnable?(row, side, voucher)
      link_to safe_join([icon, 'Create return of this serial']), new_voucher_return_path(voucher, serial: row.title),
              class: 'crm-menu-item'
    elsif (reason = warranty_return_blocked(row, side, voucher))
      content_tag(:span, safe_join([icon, content_tag(:span, safe_join(['Create return of this serial',
                                                                          content_tag(:span, reason, class: 'crm-cell-sub')]))]),
                  class: 'crm-menu-item crm-menu-item--disabled', 'aria-disabled': 'true')
    end
  end

  # The Records menu's "Create return of this sale / purchase": a return of
  # the whole invoice the row's serial was sold or bought on, opened as the
  # invoice lists' "Create return" opens it -- each line with what is left of
  # it to return, for the user to tick. Shown whatever the serial's own
  # standing (a sold serial's purchase may still have others in stock), on a
  # live sale or purchase only, to a user who may create that side's returns;
  # the return form says so when nothing is left.
  def warranty_voucher_return_menu_item(voucher)
    side = if voucher.is_a?(Sale) then 'sale'
           elsif voucher.is_a?(Purchase) then 'purchase'
           end
    return unless side && voucher.try(:deleted_at).blank? && can_create_return?(side)

    icon = content_tag(:i, '', class: 'fas fa-file-circle-minus', 'aria-hidden': 'true')
    link_to safe_join([icon, "Create return of this #{side}"]), new_voucher_return_path(voucher), class: 'crm-menu-item'
  end

  # A row's voucher page: the invoice's detail page, or the stock-take for a
  # serial a stock-take wrote off or put in.
  def warranty_voucher_path(voucher)
    voucher.is_a?(SerialAdjustment) ? serial_adjustment_path(voucher) : voucher_record_path(voucher)
  end

  # What a row's voucher is called in the warranty lists and their PDFs: its
  # code (SI-0001, VoucherCode), as on the voucher lists, else its number --
  # a voucher made before the prefixes, and a stock-take, which has no code.
  def warranty_voucher_number(voucher)
    return if voucher.nil?

    voucher.try(:code).presence || voucher.id
  end

  # The row's standing as a pill (WarrantySerial.status_sql), a dash for a row
  # with none of its own (a return or a damage row: its type says it).
  def warranty_status_pill(row, side)
    status = row.status
    return content_tag(:span, '—', class: 'crm-muted') if status.blank?

    label = SerialNumber::STATUSES.fetch(side.to_s, {}).fetch(status, status.humanize)
    content_tag(:span, label, class: "crm-pill crm-pill--#{WARRANTY_STATUS_TONES.fetch(status, 'muted')}")
  end

  # "12 Mar 2027" with the time left under it, "Expired" with the date, or a
  # dash when the product has no warranty period (products.warranty_months).
  def warranty_expiry(row, today: Time.zone.today)
    ends = row.warranty_until&.to_date
    return content_tag(:span, '—', class: 'crm-muted', title: 'No warranty period set on the product') unless ends

    if ends >= today
      safe_join([content_tag(:span, ends.strftime('%d %b %Y')),
                 content_tag(:span, "#{distance_of_time_in_words(today, ends)} left", class: 'crm-cell-sub')])
    else
      safe_join([content_tag(:span, 'Expired', class: 'crm-pill crm-pill--muted'),
                 content_tag(:span, ends.strftime('%d %b %Y'), class: 'crm-cell-sub')])
    end
  end

  # Plain text of the same, for the PDF.
  def warranty_expiry_text(row, today: Time.zone.today)
    ends = row.warranty_until&.to_date
    return '' unless ends

    ends >= today ? ends.strftime('%d %b %Y') : "Expired #{ends.strftime('%d %b %Y')}"
  end

  # The table of the General / Customer PDF (warranty_serials/report) a row
  # goes in, by its voucher: 'purchase' (bought from a supplier), 'sale' (sold
  # to a customer, deals and OutWards too) or 'other' (a return, a damage, a
  # production). A row whose voucher is gone goes by its type.
  def warranty_report_section(row)
    voucher = row.voucher
    if voucher.is_a?(Purchase) || (voucher.nil? && SerialNumber::BOUGHT_KINDS.include?(row.serial_type))
      'purchase'
    elsif voucher.is_a?(Sale) || (voucher.nil? && SerialNumber::SOLD_KINDS.include?(row.serial_type))
      'sale'
    else
      'other'
    end
  end

  # The reports' Warranty Days: how long ago the serial was bought or sold,
  # as the old warranty PDFs printed it, and under it when the warranty ends
  # (or ended) for a product with a warranty period.
  def warranty_report_days(row, now: Time.zone.now)
    return '' unless row.voucher_date

    age = distance_of_time_in_words(row.voucher_date, now)
    ends = row.warranty_until
    return age unless ends

    safe_join([age, content_tag(:div, "#{ends.to_date >= now.to_date ? 'Ends' : 'Expired'} #{ends.strftime('%d %b %Y')}",
                                class: 'wr-sub')])
  end

  def warranty_kind_label(kind)
    kind.to_s.titleize.presence || '—'
  end

  # The row's type as a pill -- +main_kinds+ (the page's purchases / sales) in
  # colour, returns and damage muted -- that opens its voucher
  # (warranty_voucher_target). Plain when there is nowhere to go.
  def warranty_type_pill(row, voucher, main_kinds)
    label = warranty_kind_label(row.serial_type)
    css = "crm-pill crm-pill--#{main_kinds.include?(row.serial_type) ? 'info' : 'muted'}"
    path, verb = warranty_voucher_target(voucher) if voucher
    return content_tag(:span, label, class: css) unless path

    link_to label, path, class: css, title: "#{verb} #{label.downcase} #{voucher.try(:code_or_number) || voucher.id}"
  end

  # Where a row's voucher opens, with the title's verb: its edit form in
  # product mode, with GST if it was saved with it (?product=true,
  # ?with_gst=true, as the legacy lists' Edit opened one) -- a production
  # voucher's daily run, where its own list edits it -- for a user who may
  # edit there; else its detail page for one who may only read; nil for one
  # who may do neither.
  def warranty_voucher_target(voucher)
    # A stock-take's adjustment opens its stock-take.
    if voucher.is_a?(SerialAdjustment)
      return module_allows?('product_warranties', :read) ? [serial_adjustment_path(voucher), 'Open'] : nil
    end

    run = voucher.try(:kind_Production?) ? voucher.daily_production : nil
    module_name = run ? 'daily_productions' : voucher_module_name(voucher)

    if module_allows?(module_name, :update)
      return [edit_daily_production_path(run), 'Edit'] if run

      mode = voucher.try(:with_gst).to_s == 'true' ? { product: true, with_gst: true } : { product: true }
      [edit_voucher_record_path(voucher, **mode), 'Edit']
    elsif module_allows?(module_name, :read)
      [run ? daily_production_path(run) : voucher_record_path(voucher), 'Open']
    end
  end
end
