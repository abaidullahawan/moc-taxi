# frozen_string_literal: true

# "Outward with Racking" -- the storage issue that releases goods from a room
# and rack and prices the rent for the period they were held.
class V2::Zerobase::ColdStorageOutwardsController < V2::Zerobase::InwardOutwardBaseController
  # The gate pass handed to the driver: what is leaving, from which room and
  # rack. Printed as an office copy and a customer copy, as legacy nakasi does.
  def nakasi
    @model_object = ColdStorageOutward.includes(cold_storage_outward_items: :product).find(params[:id])
    @items = @model_object.cold_storage_outward_items
    @total_quantity = @items.sum { |item| item.stock_qty.to_f }

    return if params[:pdf].blank?

    generate_pdf('', 'Gate-Pass-Nakasi', 'pdf.html', 'A4', false,
                 'v2/coldstorage/cold_storage_outwards/nakasi.pdf.erb')
  end

  # Re-prices rent on an existing voucher, e.g. after the rate was corrected.
  def reprice
    @model_object = ColdStorageOutward.find(params[:id])
    @model_object.recalculate_rent!
    redirect_back fallback_location: index_path,
                  notice: "Rent recalculated for outward ##{@model_object.id}."
  end

  private

  def set_basic_data
    @table_name = 'cold_storage_outwards'
    @object_name = 'cold_storage_outward'
    @model_name = 'ColdStorageOutward'
  end

  def document_label
    'Outward (with racking)'
  end

  # The gate pass this issue releases against.
  def source_model
    OrderOutward
  end

  def index_includes
    [:sys_user, :account, :staff, :order_outward, { cold_storage_outward_items: :product }]
  end

  def pdf_item_columns
    %i[id product_id marka challan_no stock_qty room_no rack_no billing_days
       panelty_pandri rent_pandri total_pandri_bill closed_date]
  end

  # The condition is parenthesised: without it an `OR` inside would bind looser
  # than the correlation predicate and the EXISTS would match every row.
  def item_matching(condition)
    "EXISTS (SELECT 1 FROM cold_storage_outward_items i " \
      "WHERE i.cold_storage_outward_id = cold_storage_outwards.id AND (#{condition}))"
  end

  def apply_report_variant(scope, report)
    settings = report.extra_json.to_h
    case settings['variant']
    when 'rent_billed'
      scope.where(item_matching('i.total_pandri_bill > 0'))
    when 'filter'
      if settings['total_pandri_bill_blank']
        # "Not billed" means the voucher carries no priced line at all, not that
        # one of its lines happens to be zero.
        scope.where.not(item_matching('i.total_pandri_bill > 0'))
      elsif settings['panelty_pandri_gt']
        scope.where(item_matching("i.panelty_pandri > #{settings['panelty_pandri_gt'].to_i}"))
      else
        scope
      end
    else scope
    end
  end

  def assign_totals(scope)
    ids = scope.reorder(nil).limit(nil).select(:id)
    items = ColdStorageOutwardItem.where(cold_storage_outward_id: ids)
    @stock_totals = items.group(:cold_storage_outward_id).sum(:stock_qty)
    @rent_totals = items.group(:cold_storage_outward_id).sum(:total_pandri_bill)
    @total_stock = items.sum(:stock_qty).to_f
    @total_rent = items.sum(:total_pandri_bill).to_f
    # Deliberately unscoped: what is still in the rooms right now, regardless of
    # which issues the current filter selected.
    @remaining_stock = ColdStorageInwardItem.sum(:balance_qty).to_f
    @stat_groups = [overview_group, rooms_group(items), parties_group(ids)]
  end

  def overview_group
    {
      key: 'overview', label: 'Issue Overview',
      cards: [
        stat_tile('Issues', hint: 'Releases from the rooms',
                  count: formatted(@model_listing_total), icon: 'fa-clipboard-list', theme: 'all'),
        stat_tile('Stock Released', hint: 'Total quantity taken out',
                  count: quantity(@total_stock), exact: exact_quantity(@total_stock), icon: 'fa-dolly', theme: 'future'),
        stat_tile('Rent Billed', hint: 'Storage rent charged on these issues',
                  count: quantity(@total_rent), exact: exact_quantity(@total_rent), icon: 'fa-file-invoice-dollar', theme: 'complete'),
        stat_tile('Still Held', hint: 'Remaining across all receipts',
                  count: quantity(@remaining_stock), exact: exact_quantity(@remaining_stock), icon: 'fa-warehouse', theme: 'today',
                  path: v2_route("v2_#{@pos_setting_sys_type_downcase}_cold_storage_inwards_path"))
      ]
    }
  end

  def rooms_group(items)
    released = items.where.not(room_no: [nil, '', '0']).group(:room_no).sum(:stock_qty)
    cards = released.sort_by { |room, _| room.to_i }.each_with_index.map do |(room, qty), index|
      stat_tile("Room #{room}", hint: 'Released out of this room',
                count: quantity(qty), exact: exact_quantity(qty), icon: 'fa-door-open', theme: cycled_theme(index))
    end

    { key: 'rooms', label: 'By Room', tile_col_class: 'col-xl-3', cards: cards,
      empty_message: 'No room numbers recorded on these issues.' }
  end

  # Who the rent was billed to, largest first.
  def parties_group(ids)
    billed = ColdStorageOutwardItem
             .joins(cold_storage_outward: :sys_user)
             .where(cold_storage_outward_id: ids)
             .group('sys_users.name').sum(:total_pandri_bill)
    cards = billed.sort_by { |_name, amount| -amount.to_f }.first(8).each_with_index.map do |(name, amount), index|
      stat_tile(name, hint: 'Storage rent billed', count: quantity(amount), exact: exact_quantity(amount),
                icon: 'fa-user-tag', theme: cycled_theme(index))
    end

    { key: 'parties', label: 'By Party', tile_col_class: 'col-xl-3', cards: cards,
      empty_message: 'No rent billed on these issues yet.' }
  end

  # Issuing against a gate pass copies its lines across, filling in the room and
  # rack from the receipt those goods were booked into.
  def prefill_from_source
    @model_object.order_outward_id = params[:order_outward_id]
    source = OrderOutward.find_by(id: params[:order_outward_id])
    return if source.blank?

    @model_object.sys_user_id = source.sys_user_id
    @model_object.cold_storage_outward_items.clear
    source.order_outward_items.each do |line|
      receipt = ColdStorageInwardItem
                .joins(:cold_storage_inward)
                .find_by(cold_storage_inwards: { sys_user_id: source.sys_user_id },
                         product_id: line.product_id, marka: line.marka, challan_no: line.challan_no)
      @model_object.cold_storage_outward_items.build(
        product_id: line.product_id, marka: line.marka, challan_no: line.challan_no,
        stock_qty: line.quantity, quantity: line.quantity,
        room_no: receipt&.room_no, rack_no: receipt&.rack_no,
        rent_pandri: receipt&.rent_pandri,
        inward_date: receipt&.cold_storage_inward&.created_at,
        closed_date: receipt&.closed_date
      )
    end
  end

  def model_object_params
    params.require(@object_name).permit(
      :sys_user_id, :account_id, :order_outward_id, :staff_id, :voucher_id,
      :total_bill, :amount, :discount_price, :status, :comment, :external_comments,
      :carriage, :loading, :with_gst, :payment_method, :bank_detail, :created_at,
      :bill_no, :user_name, :destination, :l_c, :g_d, :g_d_type, :g_d_date,
      :dispatched_to, :despatch_date, :job_no, :reference_no, :company_name,
      :party_rent, :labour,
      document_images: [],
      cold_storage_outward_items_attributes: %i[
        id product_id item_id marka challan_no stock_qty room_no rack_no
        remaining_qty quantity cost_price sale_price total_cost_price
        total_sale_price inward_date closed_date rent_pandri thakadar_mazdoori
        gst gst_amount discount_price status comment _destroy
      ]
    )
  end
end
