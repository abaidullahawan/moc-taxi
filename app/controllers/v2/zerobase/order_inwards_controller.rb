# frozen_string_literal: true

# "Inward without Racking" -- the gate entry recorded when a party's goods
# arrive, before they are assigned a room and rack.
class V2::Zerobase::OrderInwardsController < V2::Zerobase::InwardOutwardBaseController
  # Products already booked in for a party, for the cascading selects.
  def lot_options_payload
    case params[:step]
    when 'products'
      Product.where(item_type_id: params[:item_type_id]).select(:id, :title, :code)
    when 'parties'
      sys_user_ids = OrderInward.joins(:order_inward_items)
                                .where(order_inward_items: { product_id: params[:product_id] })
                                .distinct.pluck(:sys_user_id)
      SysUser.where(id: sys_user_ids).select(:id, :name)
    else
      []
    end
  end

  # Warns that this marka/challan has already been racked for this party, so the
  # same goods are not booked in twice.
  def duplicate_challan
    challans = ColdStorageInwardItem
               .joins(:cold_storage_inward)
               .where(cold_storage_inwards: { sys_user_id: params[:party_id] },
                      product_id: params[:product_id], marka: params[:marka_no],
                      challan_no: params[:challan_no])
               .pluck(:challan_no)
    render json: { duplicates: challans }
  end

  private

  def set_basic_data
    @table_name = 'order_inwards'
    @object_name = 'order_inward'
    @model_name = 'OrderInward'
  end

  def document_label
    'Inward (without racking)'
  end

  def index_includes
    [:sys_user, :account, { order_inward_items: :product }]
  end

  def pdf_item_columns
    %i[id product_id quantity marka builty_no vehicle_no challan_no]
  end

  # Racked quantity per gate entry, as a correlated subquery so the variants
  # stay a single scope the exporters can count and page over.
  RACKED_QTY = <<~SQL.squish
    COALESCE((SELECT SUM(i.stock_qty) FROM cold_storage_inward_items i
              JOIN cold_storage_inwards c ON c.id = i.cold_storage_inward_id
              WHERE c.order_inward_id = order_inwards.id AND c.deleted_at IS NULL), 0)
  SQL

  BOOKED_QTY = <<~SQL.squish
    COALESCE((SELECT SUM(l.quantity) FROM order_inward_items l
              WHERE l.order_inward_id = order_inwards.id), 0)
  SQL

  def apply_report_variant(scope, report)
    case report.extra_json.to_h['variant']
    when 'awaiting_racking' then scope.where("#{RACKED_QTY} < #{BOOKED_QTY}")
    when 'fully_racked'     then scope.where("#{RACKED_QTY} >= #{BOOKED_QTY} AND #{BOOKED_QTY} > 0")
    else scope
    end
  end

  # Booked quantity per gate entry, and how much of it has since been racked,
  # so the list can show what is still outstanding.
  def assign_totals(scope)
    ids = scope.reorder(nil).limit(nil).select(:id)
    @booked_totals = OrderInwardItem.where(order_inward_id: ids).group(:order_inward_id).sum(:quantity)
    @racked_totals = ColdStorageInwardItem
                     .joins(:cold_storage_inward)
                     .where(cold_storage_inwards: { order_inward_id: ids })
                     .group('cold_storage_inwards.order_inward_id')
                     .sum(:stock_qty)
    @stat_groups = [overview_group, racking_status_group, recent_group]
  end

  def overview_group
    booked = @booked_totals.values.sum.to_f
    racked = @racked_totals.values.sum.to_f
    {
      key: 'overview', label: 'Gate Entry Overview',
      cards: [
        stat_tile('Gate Entries', hint: 'Arrivals recorded at the gate',
                  count: formatted(@model_listing_total), icon: 'fa-clipboard-list', theme: 'all'),
        stat_tile('Booked', hint: 'Quantity declared on arrival',
                  count: quantity(booked), exact: exact_quantity(booked), icon: 'fa-boxes', theme: 'future'),
        stat_tile('Racked', hint: 'Placed into a room and rack',
                  count: quantity(racked), exact: exact_quantity(racked), icon: 'fa-warehouse', theme: 'complete',
                  path: v2_route("v2_#{@pos_setting_sys_type_downcase}_cold_storage_inwards_path")),
        stat_tile('Awaiting Racking', hint: 'Still to be assigned a room',
                  count: quantity(booked - racked), exact: exact_quantity(booked - racked), icon: 'fa-hourglass-half', theme: 'past')
      ]
    }
  end

  # How far each gate entry has got through racking. Compared in Ruby off the
  # two totals hashes rather than re-querying per row.
  def racking_status_group
    full = partial = none = 0
    @booked_totals.each do |id, booked|
      racked = @racked_totals[id].to_f
      if racked.zero? then none += 1
      elsif (booked.to_f - racked).abs < 0.005 then full += 1
      else partial += 1
      end
    end

    {
      key: 'racking_status', label: 'Racking Progress', tile_col_class: 'col-xl-4',
      cards: [
        stat_tile('Fully Racked', hint: 'Every lot placed into storage',
                  count: formatted(full), icon: 'fa-check-circle', theme: 'complete'),
        stat_tile('Partly Racked', hint: 'Some lots still on the floor',
                  count: formatted(partial), icon: 'fa-adjust', theme: 'today'),
        stat_tile('Not Racked', hint: 'No storage receipt raised yet',
                  count: formatted(none), icon: 'fa-exclamation-circle', theme: 'past')
      ]
    }
  end

  def recent_group
    today = OrderInward.where(created_at: Time.zone.now.all_day)
    month = OrderInward.where(created_at: Time.zone.now.all_month)
    {
      key: 'recent', label: 'Recent Activity',
      cards: [
        stat_tile('Entries Today', hint: 'Arrivals booked in today',
                  count: formatted(today.count), icon: 'fa-truck-loading', theme: 'today'),
        stat_tile('Quantity Today', hint: 'Declared on today\'s arrivals',
                  count: quantity(OrderInwardItem.where(order_inward_id: today.select(:id)).sum(:quantity)),
                  icon: 'fa-boxes', theme: 'today'),
        stat_tile('Entries This Month', hint: 'Arrivals booked in this month',
                  count: formatted(month.count), icon: 'fa-calendar-alt', theme: 'future'),
        stat_tile('Quantity This Month', hint: 'Declared this month',
                  count: quantity(OrderInwardItem.where(order_inward_id: month.select(:id)).sum(:quantity)),
                  icon: 'fa-layer-group', theme: 'future')
      ]
    }
  end

  def model_object_params
    params.require(@object_name).permit(
      :sys_user_id, :account_id, :voucher_id, :total_bill, :amount, :discount_price,
      :status, :comment, :external_comments, :carriage, :loading, :with_gst,
      :payment_method, :bank_detail, :created_at,
      document_images: [],
      order_inward_items_attributes: %i[
        id product_id item_id quantity marka builty_no vehicle_no challan_no
        cost_price sale_price total_cost_price total_sale_price status comment _destroy
      ]
    )
  end
end
