# frozen_string_literal: true

# "Inward with Racking" -- the storage receipt that assigns a party's goods to a
# room and rack and starts the rent clock.
class V2::Zerobase::ColdStorageInwardsController < V2::Zerobase::InwardOutwardBaseController
  ROOMS = %w[1 2 3 4 5].freeze

  # Stock still held, broken down by room and by product. This is the report the
  # cold store actually runs -- it used to be three near-identical actions
  # (stock_report_in_out / seasonal_stock_report / stock_report_by_arti) each
  # merging an InWard aggregate with an OutWard aggregate from one table.
  def stock_report
    @q = ColdStorageInwardItem.joins(:cold_storage_inward, :product).ransack(params[:q])
    @p = ColdStorageOutwardItem.joins(:cold_storage_outward, :product).ransack(params[:q])

    @by_room = merge_totals(@q.result.group(:room_no).sum(:stock_qty),
                            @p.result.group(:room_no).sum(:stock_qty))
    @by_product = merge_totals(@q.result.group('products.title').sum(:stock_qty),
                               @p.result.group('products.title').sum(:stock_qty))
    @by_party = merge_totals(
      @q.result.joins(cold_storage_inward: :sys_user).group('sys_users.name').sum(:stock_qty),
      @p.result.joins(cold_storage_outward: :sys_user).group('sys_users.name').sum(:stock_qty)
    )

    @inward_total = @q.result.sum(:stock_qty).to_f
    @outward_total = @p.result.sum(:stock_qty).to_f
    @remaining_total = @inward_total - @outward_total

    return if params[:pdf].blank?

    generate_pdf('', 'Stock-Report', 'pdf.html', 'A4', false,
                 'v2/coldstorage/cold_storage_inwards/stock_report.pdf.erb')
  end

  # The party's storage bill: every receipt with the outwards drawn against it.
  def rent_bill
    @model_object = ColdStorageInward.find(params[:id])
    @lines = @model_object.cold_storage_inward_items.includes(:product).map do |item|
      { item: item, outwards: item.outward_items.includes(:cold_storage_outward).order(:closed_date) }
    end

    return if params[:pdf].blank?

    generate_pdf(@lines.as_json, 'Rent-Bill', 'pdf.html', 'A4', false,
                 'v2/coldstorage/cold_storage_inwards/rent_bill.pdf.erb')
  end

  # The aarti bill worksheet: every party's closed-out receipts with what they
  # owe. Covers both legacy actions -- list_for_arti_bill showed only receipts
  # whose every line has been closed, list_for_arti_bill_report showed all --
  # which differed by that one filter and nothing else, so they become a toggle.
  def arti_bill_list
    @suppliers = SysUser.all
    @only_closed = params[:only_closed] != '0'

    @q = ColdStorageInward.includes(cold_storage_inward_items: :product).ransack(params[:q])
    @receipts = params[:q].present? ? arti_bill_rows(@q.result.distinct.order(:created_at)) : []
    @parties = @receipts.group_by { |receipt| receipt[:name] }

    return if params[:pdf].blank?

    generate_pdf(@receipts.as_json, 'Arti-Bill-List', 'pdf.html', 'A4', false,
                 'v2/coldstorage/cold_storage_inwards/arti_bill_list.pdf.erb')
  end

  # In vs out quantity per product for one party. Legacy stock_report_by_arti.
  def stock_by_party
    @suppliers = SysUser.all
    @products = Product.all

    @inward_products = party_stock(ColdStorageInwardItem, :cold_storage_inward)
    @outward_products = party_stock(ColdStorageOutwardItem, :cold_storage_outward)
    @product_titles = (@inward_products.keys | @outward_products.keys).sort
    @inward_products_total = @inward_products.values.sum(&:to_f)
    @outward_products_total = @outward_products.values.sum(&:to_f)

    return if params[:pdf].blank?

    generate_pdf('', 'Stock-By-Party', 'pdf.html', 'A4', false,
                 'v2/coldstorage/cold_storage_inwards/stock_by_party.pdf.erb')
  end

  private

  # Legacy groups by product title and sums `quantity` here -- not stock_qty --
  # so the two reports deliberately read different columns. Kept as-is.
  def party_stock(item_class, document)
    table = document.to_s.pluralize
    scope = item_class.joins(document, :product)
    scope = scope.where(table => { sys_user_id: params[:party_id] }) if params[:party_id].present?
    scope = scope.where(product_id: params[:product_id]) if params[:product_id].present?
    scope = scope.where("#{table}.created_at >= ?", params[:from].to_date.beginning_of_day) if params[:from].present?
    scope = scope.where("#{table}.created_at <= ?", params[:to].to_date.end_of_day) if params[:to].present?
    scope.group('products.title').sum(:quantity)
  end

  # One entry per receipt, with its lines collapsed by close date -- the shape
  # the legacy worksheet prints (one line per marka released on a date).
  def arti_bill_rows(scope)
    scope.filter_map do |receipt|
      items = receipt.cold_storage_inward_items
      next if @only_closed && items.any? { |item| item.closed_date.blank? }

      { id: receipt.id, name: receipt.sys_user&.name,
        date: receipt.created_at&.strftime('%d-%b-%y'),
        total_quantity: items.sum { |item| item.stock_qty.to_f },
        total_mazdoori: items.sum { |item| item.total_mazdoori.to_f },
        total_bill: items.sum { |item| item.total_pandri_bill.to_f },
        groups: arti_bill_groups(items) }
    end
  end

  def arti_bill_groups(items)
    items.group_by { |item| item.closed_date&.strftime('%d-%b-%y') }.map do |close_date, lines|
      { close_date: close_date, marka: lines.first.marka, vehicle_no: lines.first.vehicle_no,
        quantity: lines.sum { |line| line.stock_qty.to_f },
        amount: lines.sum { |line| line.total_mazdoori.to_f + line.total_pandri_bill.to_f } }
    end
  end

  def merge_totals(inward, outward)
    inward.merge(outward) { |_key, in_qty, out_qty| in_qty.to_f - out_qty.to_f }
  end

  def set_basic_data
    @table_name = 'cold_storage_inwards'
    @object_name = 'cold_storage_inward'
    @model_name = 'ColdStorageInward'
  end

  def document_label
    'Inward (with racking)'
  end

  # The gate entry this receipt racks.
  def source_model
    OrderInward
  end

  def index_includes
    [:sys_user, :account, :staff, :order_inward, { cold_storage_inward_items: :product }]
  end

  def pdf_item_columns
    %i[id product_id marka builty_no vehicle_no challan_no stock_qty room_no rack_no
       balance_qty rent_pandri total_pandri_bill]
  end

  HELD_QTY = <<~SQL.squish
    COALESCE((SELECT SUM(i.balance_qty) FROM cold_storage_inward_items i
              WHERE i.cold_storage_inward_id = cold_storage_inwards.id), 0)
  SQL

  def apply_report_variant(scope, report)
    case report.extra_json.to_h['variant']
    when 'still_held' then scope.where("#{HELD_QTY} > 0.005")
    when 'cleared'    then scope.where("#{HELD_QTY} <= 0.005")
    # Oldest lots first, still holding stock -- what to chase for collection.
    when 'aging'      then scope.where("#{HELD_QTY} > 0.005").reorder(created_at: :asc)
    when 'wages'      then scope.where.not(staff_id: nil)
    else scope
    end
  end

  def assign_totals(scope)
    ids = scope.reorder(nil).limit(nil).select(:id)
    items = ColdStorageInwardItem.where(cold_storage_inward_id: ids)
    @stock_totals = items.group(:cold_storage_inward_id).sum(:stock_qty)
    @total_stock = items.sum(:stock_qty).to_f
    @total_balance = items.sum(:balance_qty).to_f
    @stat_groups = [overview_group, rooms_group(items), products_group(items)]
  end

  def overview_group
    {
      key: 'overview', label: 'Storage Overview',
      cards: [
        stat_tile('Receipts', hint: 'Lots placed into storage',
                  count: formatted(@model_listing_total), icon: 'fa-clipboard-list', theme: 'all'),
        stat_tile('Stock Received', hint: 'Total quantity booked in',
                  count: quantity(@total_stock), exact: exact_quantity(@total_stock), icon: 'fa-boxes', theme: 'future'),
        stat_tile('Still Held', hint: 'Remaining in the rooms today',
                  count: quantity(@total_balance), exact: exact_quantity(@total_balance), icon: 'fa-warehouse', theme: 'today'),
        stat_tile('Issued', hint: 'Released back to the parties',
                  count: quantity(@total_stock - @total_balance), exact: exact_quantity(@total_stock - @total_balance), icon: 'fa-pallet', theme: 'complete',
                  path: v2_route("v2_#{@pos_setting_sys_type_downcase}_cold_storage_outwards_path"))
      ]
    }
  end

  # What is still sitting in each cold room -- the number the floor staff want.
  def rooms_group(items)
    remaining = items.where.not(room_no: [nil, '', '0']).group(:room_no).sum(:balance_qty)
    cards = remaining.sort_by { |room, _| room.to_i }.each_with_index.map do |(room, qty), index|
      stat_tile("Room #{room}", hint: 'Stock still held in this room',
                count: quantity(qty), exact: exact_quantity(qty), icon: 'fa-door-closed', theme: cycled_theme(index))
    end

    { key: 'rooms', label: 'By Room', tile_col_class: 'col-xl-3', cards: cards,
      empty_message: 'No room numbers recorded on these receipts.' }
  end

  def products_group(items)
    remaining = items.joins(:product).group('products.title').sum(:balance_qty)
    cards = remaining.sort_by { |_title, qty| -qty.to_f }.first(8).each_with_index.map do |(title, qty), index|
      stat_tile(title, hint: 'Still held across all rooms',
                count: quantity(qty), exact: exact_quantity(qty), icon: 'fa-cubes', theme: cycled_theme(index))
    end

    { key: 'products', label: 'By Product', tile_col_class: 'col-xl-3', cards: cards,
      empty_message: 'No products recorded on these receipts.' }
  end

  # Racking a gate entry copies its lines across, so the operator only has to
  # add the room and rack.
  def prefill_from_source
    @model_object.order_inward_id = params[:order_inward_id]
    source = OrderInward.find_by(id: params[:order_inward_id])
    return if source.blank?

    @model_object.sys_user_id = source.sys_user_id
    @model_object.cold_storage_inward_items.clear
    source.order_inward_items.each do |line|
      @model_object.cold_storage_inward_items.build(
        product_id: line.product_id, marka: line.marka, builty_no: line.builty_no,
        vehicle_no: line.vehicle_no, challan_no: line.challan_no,
        stock_qty: line.quantity, quantity: line.quantity
      )
    end
  end

  def model_object_params
    params.require(@object_name).permit(
      :sys_user_id, :account_id, :order_inward_id, :staff_id, :voucher_id,
      :total_bill, :amount, :discount_price, :status, :comment, :external_comments,
      :carriage, :loading, :with_gst, :payment_method, :bank_detail, :created_at,
      :bill_no, :user_name, :destination, :l_c, :g_d, :g_d_type, :g_d_date,
      :dispatched_to, :despatch_date, :job_no, :reference_no, :company_name,
      :party_rent, :labour,
      document_images: [],
      cold_storage_inward_items_attributes: %i[
        id product_id item_id marka builty_no vehicle_no challan_no stock_qty
        room_no rack_no quantity cost_price sale_price total_cost_price
        total_sale_price inward_date closed_date rent_pandri thakadar_mazdoori
        gst gst_amount discount_price status comment _destroy
      ]
    )
  end
end
