module V2
  module Concerns
    module ItemTypes
      extend ActiveSupport::Concern

      def default_item_types_report(model_name, ransack_object)
        model = model_name.constantize
        titles = ransack_object.result.pluck(:title).uniq
        data = {}

        titles.each do |title|
          count = model.find_by(title: title)&.products&.count || 0
          data[title] = count
        end

        data
      end

      def products_count_per_item_type(model_name, ransack_object)
        model = model_name.constantize
        grouped_counts = model.joins(:products).group(:title).count
        grouped_counts.transform_keys(&:to_s)
      end

      def item_type_usage_frequency_over_time(model_name, ransack_object)
        model = model_name.constantize
        raw_data = ransack_object.result.group("DATE(created_at)").order("DATE(created_at)").count
        raw_data.transform_keys { |date| date.to_s }
      end

      def stock_summary_by_item_type(model_name, ransack_object)
        model = model_name.constantize
        raw_data = ransack_object.result.joins(:products).group(:title).sum(:stock)
        raw_data.transform_keys(&:to_s)
      end

      def average_price_per_item_type(model_name, ransack_object)
        model = model_name.constantize
        raw_data = ransack_object.result.joins(:products).group(:title).average(:cost)
        raw_data.transform_keys(&:to_s).transform_values { |v| v.to_f.round(2) }
      end

      def most_and_least_popular_item_types(model_name, ransack_object)
        model = model_name.constantize
        counts = model.joins(:products).group(:title).count
        {
          most_popular: counts.max_by { |_, v| v }&.first,
          least_popular: counts.min_by { |_, v| v }&.first
        }
      end

      def inactive_item_types(model_name, ransack_object)
        model = model_name.constantize
        ransack_object.result.where(active: false).group(:title).count
      end

      def item_type_trends(model_name, ransack_object)
        model = model_name.constantize
        raw_data = ransack_object.result
                                .group(Arel.sql("DATE_FORMAT(created_at, '%Y-%m')"), :title)
                                .order(Arel.sql("DATE_FORMAT(created_at, '%Y-%m')"))
                                .count

        data = {}
        raw_data.each do |(month, title), count|
          data["#{title} (#{month})"] = count
        end
        data
      end

      def item_type_value_report(model_name, ransack_object)
        model = model_name.constantize
        raw_data = ransack_object.result
                                .joins(:products)
                                .group(:title)
                                .sum(Arel.sql('products.stock * products.cost'))
        raw_data.transform_keys(&:to_s).transform_values { |v| v.to_f.round(2) }
      end

      def active_item_types(model_name, ransack_object)
        model = model_name.constantize
        ransack_object.result.where(active: true).group(:title).count
      end
    end
  end
end
