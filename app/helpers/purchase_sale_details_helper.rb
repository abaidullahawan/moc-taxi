module PurchaseSaleDetailsHelper
  # Legacy saleman namespace views still call this; taxi-only app routes at /taxi/sys_users.
  def saleman_sys_users_path(**options)
    taxi_sys_users_path(**options)
  end
  # Tour rows on the taxi sale list (Copy / WhatsApp): one block per line item,
  # sorted by tour datetime (purchase_sale_items.expiry_date). When the list is
  # filtered by tour date (q[purchase_sale_items_expiry_date_*]), only lines in
  # range are included — same rule as _sale_details.pdf.erb.
  def purchase_sale_items_for_tour_copy(purchase_sale_detail)
    items = purchase_sale_detail.purchase_sale_items.to_a
    from = params.dig(:q, :purchase_sale_items_expiry_date_gteq).presence
    to = params.dig(:q, :purchase_sale_items_expiry_date_lteq).presence

    if from.present? || to.present?
      from_time = from.present? ? from.to_time : nil
      to_time = to.present? ? to.to_time : nil
      items = items.select do |item|
        next false if item.expiry_date.blank?

        (from_time.nil? || item.expiry_date >= from_time) &&
          (to_time.nil? || item.expiry_date <= to_time)
      end
    end

    items.sort_by { |item| item.expiry_date || Time.zone.at(0) }
  end

  # Clipboard / WhatsApp body for one tour line on the taxi sale list.
  def taxi_tour_copy_block(purchase_sale_detail, item)
    tour_at = item.expiry_date
    lines = [
      "Booking No: #{purchase_sale_detail.reference_no}",
      tour_at.present? ? "Date: #{tour_at.strftime('%d/%m/%Y')}" : 'Date: ',
      tour_at.present? ? "Time: #{tour_at.strftime('%I:%M %p')}" : 'Time: ',
      "Company No: #{purchase_sale_detail.id}",
      "Company: #{purchase_sale_detail.sys_user&.name}",
      "Customer Name: #{purchase_sale_detail.l_c}",
      "Cell No: #{purchase_sale_detail.job_no}",
      "Route: #{item.product&.title}",
      "Vehicle: #{item.size_13}",
      "Quantity: #{item.quantity}",
      "Arrival Flight NO: #{purchase_sale_detail.comment}",
      "Makkah Hotel Name: #{purchase_sale_detail.makkah_hotel}",
      "No of Person: #{purchase_sale_detail.company_name}",
      "Amount: #{item.total_sale_price}",
      '',
      "Note: #{purchase_sale_detail.qr_code}"
    ]
    lines.join("\n")
  end

  def purchase_sale_tour_copy_text(purchase_sale_detail)
    purchase_sale_items_for_tour_copy(purchase_sale_detail).map do |item|
      taxi_tour_copy_block(purchase_sale_detail, item)
    end.join("\n\n")
  end

  # Sale book index: all route names on one voucher row (pickup order).
  def purchase_sale_route_titles_joined(purchase_sale_detail)
    purchase_sale_items_for_tour_copy(purchase_sale_detail)
      .map { |item| item.product&.title }
      .compact
      .join(' · ')
      .presence || '—'
  end
end