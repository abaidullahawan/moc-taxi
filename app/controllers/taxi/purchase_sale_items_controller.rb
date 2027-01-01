# frozen_string_literal: true

# Ride-level sale book: one table row per route (purchase_sale_item) at
# /purchase_sale_items?sale=true. Invoice-wise list stays on purchase_sale_details.
class Taxi::PurchaseSaleItemsController < Taxi::PurchaseSaleDetailsController
  before_action :prepare_routes_list_params, only: :index
  before_action :mark_routes_list_page, only: :index

  private

  def prepare_routes_list_params
    return if params[:sale].present? || params[:return].present?

    params[:sale] = 'true'
  end

  def mark_routes_list_page
    @taxi_sale_routes_list = true
  end

  def taxi_sale_index_line_by_ride?
    params[:sale].present?
  end
end