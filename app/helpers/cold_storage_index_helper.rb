# frozen_string_literal: true

# Row helpers for the cold-storage document lists
# (v2/coldstorage/shared/_crm_index and the four documents' _crm_row partials).
module ColdStorageIndexHelper
  # The per-document row actions the old Alpine row menu carried, as
  # { label:, path:, icon:, opts: } for v2/coldstorage/shared/_crm_row_menu.
  def cs_row_extras(record)
    sys = @pos_setting_sys_type_downcase
    case @table_name
    when 'cold_storage_inwards'
      [{ label: 'Rent bill', icon: 'fa-file-invoice-dollar', opts: { target: '_blank' },
         path: v2_route("rent_bill_v2_#{sys}_cold_storage_inward_path", record) }]
    when 'order_inwards'
      return [] if cs_awaiting_rack(record).abs < 0.005

      [{ label: 'Rack these goods', icon: 'fa-warehouse',
         path: v2_route("new_v2_#{sys}_cold_storage_inward_path", order_inward_id: record.id) }]
    when 'order_outwards'
      return [] if record.cold_storage_outwards.any?

      [{ label: 'Issue from racking', icon: 'fa-dolly',
         path: v2_route("new_v2_#{sys}_cold_storage_outward_path", order_outward_id: record.id) }]
    when 'cold_storage_outwards'
      extras = [{ label: 'Gate pass (Nakasi)', icon: 'fa-print', opts: { target: '_blank' },
                  path: v2_route("nakasi_v2_#{sys}_cold_storage_outward_path", record) }]
      if check_can_update(@module_permission)
        extras << { label: 'Recalculate rent', icon: 'fa-calculator',
                    opts: { method: :patch, data: { turbo: false, confirm: "Re-price the rent on voucher ##{record.id}?" } },
                    path: v2_route("reprice_v2_#{sys}_cold_storage_outward_path", record) }
      end
      extras
    else
      []
    end
  end

  # Gate entry: quantity booked at the gate, and how much of it has been racked.
  # The controller's totals cover the filtered live set; an archived row falls
  # back to its own lines.
  def cs_booked(record)
    (@booked_totals || {}).fetch(record.id) { record.line_items.sum { |i| i.quantity.to_f } }.to_f
  end

  def cs_racked(record)
    (@racked_totals || {}).fetch(record.id) do
      ColdStorageInwardItem.joins(:cold_storage_inward)
                           .where(cold_storage_inwards: { order_inward_id: record.id }).sum(:stock_qty)
    end.to_f
  end

  def cs_awaiting_rack(record)
    cs_booked(record) - cs_racked(record)
  end

  # Racked documents: stock on the document, from the controller's totals or
  # the record's own lines.
  def cs_stock(record)
    (@stock_totals || {}).fetch(record.id) { record.line_items.sum { |i| i.stock_qty.to_f } }.to_f
  end

  def cs_rent(record)
    (@rent_totals || {}).fetch(record.id) { record.line_items.sum { |i| i.total_pandri_bill.to_f } }.to_f
  end

  def cs_qty(value)
    number_with_precision(value.to_f, precision: 2, delimiter: ',', strip_insignificant_zeros: true)
  end

  def cs_status_pill(status)
    s = status.to_s
    tone = { 'Clear' => 'ok', 'UnClear' => 'warn', 'Cancel' => 'danger', 'Pending' => 'warn' }[s] || 'muted'
    tag.span(s.presence || '—', class: "crm-pill crm-pill--#{tone}")
  end

  # "marka / challan" for the first lots, and how many more.
  def cs_lots(items, limit: 2)
    lines = items.first(limit).map do |i|
      tag.span("#{i.marka.presence || '—'} / #{i.challan_no.presence || '—'}", class: 'crm-note-line cs-lot')
    end
    lines << tag.span("+#{items.size - limit} more", class: 'crm-note-line crm-muted') if items.size > limit
    safe_join(lines)
  end
end
