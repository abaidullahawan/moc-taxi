# frozen_string_literal: true

# The stock transfers list's Analytics (/analytics?model=StockTransfer): one
# method per Report row of report_model 'stock_transfers', named after its
# title (AnalyticsController#normalize_title). Each returns { label => number },
# which partials/_analytics charts.
#
# The rows come from db/migrate/20261127100000_add_stock_transfer_reports.rb
# (and the reports seed). AnalyticsController ransacks the whole table, so
# each method reads only the transfers touching the user's branches, as the
# list does.
module V2
  module Concerns
    # The stock transfers list's Analytics charts (see the top of this file).
    module StockTransfers
      extend ActiveSupport::Concern

      # "Stock transfers per route": how many transfers went each way.
      def stock_transfers_per_route(_model_name, ransack_object)
        transfers = stock_transfers_for_analytics(ransack_object)
        counts = Hash.new(0)
        transfers.group(:from_branch_id, :to_branch_id).count.each do |(from, to), count|
          counts["#{Branch.title_for(from)} → #{Branch.title_for(to)}"] += count
        end
        @model_details = counts.sort_by { |_, count| -count }.to_h
      end

      # "Stock transfer quantity per product": the quantity moved of each
      # product or raw item, the 20 most moved.
      def stock_transfer_quantity_per_product(_model_name, ransack_object)
        sums = StockTransfer.lines_as_they_stand(stock_transfers_for_analytics(ransack_object))
                            .group(:product_id, :item_id).sum(:quantity)
        titles = stock_transfer_line_titles(sums.keys)
        quantities = Hash.new(0.0)
        sums.each { |key, quantity| quantities[titles[key]] += quantity.to_f.round(2) }
        @model_details = quantities.sort_by { |_, quantity| -quantity }.first(20).to_h
      end

      # "Stock transfers per month", by the app's zone (Karachi), oldest first.
      def stock_transfers_per_month(_model_name, ransack_object)
        transfers = stock_transfers_for_analytics(ransack_object)
        @model_details = transfers.reorder(:created_at).pluck(:created_at)
                                  .group_by { |time| time.in_time_zone.strftime('%Y-%m') }
                                  .transform_keys { |month| Date.strptime(month, '%Y-%m').strftime('%b %Y') }
                                  .transform_values(&:size)
      end

      private

      def stock_transfers_for_analytics(ransack_object)
        ransack_object.result.in_branches(Current.branch_ids)
      end

      # [product_id, item_id] => its title; a raw item says so.
      def stock_transfer_line_titles(keys)
        products = Product.unscoped.where(id: keys.map(&:first).compact).pluck(:id, :title).to_h
        items = Item.unscoped.where(id: keys.map(&:last).compact).pluck(:id, :title).to_h
        keys.to_h do |product_id, item_id|
          title = if item_id
                    "#{items[item_id] || "Item ##{item_id}"} (raw item)"
                  else
                    products[product_id] || "Product ##{product_id}"
                  end
          [[product_id, item_id], title]
        end
      end
    end
  end
end
