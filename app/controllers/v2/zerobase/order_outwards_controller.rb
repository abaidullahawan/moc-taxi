# frozen_string_literal: true

# "Outward without Racking" -- the gate pass recorded when a party's goods
# leave, independent of which room/rack they came out of.
class V2::Zerobase::OrderOutwardsController < V2::Zerobase::InwardOutwardBaseController
  private

  def set_basic_data
    @table_name = 'order_outwards'
    @object_name = 'order_outward'
    @model_name = 'OrderOutward'
  end

  def document_label
    'Outward (without racking)'
  end

  def index_includes
    [:sys_user, :account, { order_outward_items: :product }]
  end

  def pdf_item_columns
    %i[id product_id quantity marka builty_no vehicle_no challan_no]
  end

  ISSUED = <<~SQL.squish
    EXISTS (SELECT 1 FROM cold_storage_outwards c
            WHERE c.order_outward_id = order_outwards.id AND c.deleted_at IS NULL)
  SQL

  def apply_report_variant(scope, report)
    case report.extra_json.to_h['variant']
    when 'pending_issue' then scope.where("NOT #{ISSUED}")
    when 'issued'        then scope.where(ISSUED)
    else scope
    end
  end

  def assign_totals(scope)
    ids = scope.reorder(nil).limit(nil).select(:id)
    @booked_totals = OrderOutwardItem.where(order_outward_id: ids).group(:order_outward_id).sum(:quantity)
    @issued_total = ColdStorageOutward.where(order_outward_id: ids).distinct.count(:order_outward_id)
    @stat_groups = [overview_group, recent_group]
  end

  def overview_group
    {
      key: 'overview', label: 'Gate Pass Overview',
      cards: [
        stat_tile('Gate Passes', hint: 'Departures recorded at the gate',
                  count: formatted(@model_listing_total), icon: 'fa-clipboard-list', theme: 'all'),
        stat_tile('Released', hint: 'Quantity leaving the premises',
                  count: quantity(@booked_totals.values.sum), exact: exact_quantity(@booked_totals.values.sum), icon: 'fa-dolly', theme: 'future'),
        stat_tile('Issued From Racking', hint: 'Matched to a storage issue',
                  count: formatted(@issued_total), icon: 'fa-pallet', theme: 'complete',
                  path: v2_route("v2_#{@pos_setting_sys_type_downcase}_cold_storage_outwards_path")),
        stat_tile('Pending Issue', hint: 'No storage issue raised yet',
                  count: formatted(@model_listing_total - @issued_total),
                  icon: 'fa-hourglass-half', theme: 'past')
      ]
    }
  end

  def recent_group
    today = OrderOutward.where(created_at: Time.zone.now.all_day)
    month = OrderOutward.where(created_at: Time.zone.now.all_month)
    {
      key: 'recent', label: 'Recent Activity',
      cards: [
        stat_tile('Passes Today', hint: 'Departures recorded today',
                  count: formatted(today.count), icon: 'fa-dolly', theme: 'today'),
        stat_tile('Quantity Today', hint: 'Released today',
                  count: quantity(OrderOutwardItem.where(order_outward_id: today.select(:id)).sum(:quantity)),
                  icon: 'fa-boxes', theme: 'today'),
        stat_tile('Passes This Month', hint: 'Departures recorded this month',
                  count: formatted(month.count), icon: 'fa-calendar-alt', theme: 'future'),
        stat_tile('Quantity This Month', hint: 'Released this month',
                  count: quantity(OrderOutwardItem.where(order_outward_id: month.select(:id)).sum(:quantity)),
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
      order_outward_items_attributes: %i[
        id product_id item_id quantity marka builty_no vehicle_no challan_no
        cost_price sale_price total_cost_price total_sale_price status comment _destroy
      ]
    )
  end
end
