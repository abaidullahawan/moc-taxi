# frozen_string_literal: true

module Restaurant
  # The floor ("biller"): every table by area, free or with its open order, and
  # the open takeaway / delivery orders. #menu is the order screen's product
  # grid for one category or a search, fetched as the category bar is used.
  class FloorController < BaseController
    MENU_LIMIT = 120

    # The tabs above the tables filter them: one area, or the takeaway and
    # delivery orders (?area=<id> | counter | all). The choice is kept in the
    # session, so a waiter on the Family section comes back to it from an
    # order. The figures at the top are always the whole room.
    def show
      @all_areas = DiningArea.active.ordered.includes(:tables).to_a
      open_orders = Order.open.includes(:items, :table).to_a
      @orders_by_table = open_orders.select(&:table_id).index_by(&:table_id)
      @counter_orders = open_orders.reject(&:table_id).sort_by(&:opened_at)

      @area_filter = area_filter
      @areas = case @area_filter
               when nil then @all_areas
               when 'counter' then []
               else @all_areas.select { |area| area.id == @area_filter }
               end
      @show_counter = @area_filter.nil? || @area_filter == 'counter'
    end

    def menu
      @products = menu_products.limit(MENU_LIMIT).to_a
      render partial: 'restaurant/orders/menu_grid', locals: { products: @products, limit: MENU_LIMIT }
    end

    private

    # nil (every area), an area's id, or 'counter'. An area since switched off
    # or deleted falls back to every area.
    def area_filter
      session[:restaurant_area] = params[:area] == 'all' ? nil : params[:area].presence if params.key?(:area)
      chosen = session[:restaurant_area]
      return 'counter' if chosen == 'counter'

      id = chosen.to_i
      id if @all_areas.any? { |area| area.id == id }
    end

    def menu_products
      scope = Product.where(product_type: [nil, Product.product_types[:product]]).with_attached_profile_image.order(:title)
      if params[:q].present?
        term = "%#{Product.sanitize_sql_like(params[:q].to_s.strip)}%"
        scope = scope.where('products.title LIKE ? OR products.code LIKE ?', term, term)
      end
      scope = scope.where(product_category_id: params[:category_id]) if params[:category_id].present?
      scope
    end
  end
end
