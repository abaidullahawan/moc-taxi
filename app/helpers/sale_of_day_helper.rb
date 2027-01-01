# frozen_string_literal: true

# Formatting for the Sale of the Day band
# (views/pos/purchase_sale_details/_sale_of_day.html.erb).
#
# Money, counts and the delta caret all come from SalesSummaryHelper — this
# screen deliberately shares that vocabulary so the two read as one product.
# Only the growth rule differs, and only because the grain does.
module SaleOfDayHelper
  # A day's ranking table compares one day against one day, so its bases are
  # small and volatile: a category that took 2,000 last Friday and 7,000 this
  # Friday is "+250%", which is arithmetically right and tells the reader
  # nothing they can act on. Past a tripling the multiplier reads better and
  # costs less width in a dense column.
  #
  # SalesSummaryHelper#sales_change_tag makes the same switch at 10×, which is
  # the right threshold for a month-over-month summary where the bases are
  # large enough for a percentage to stay meaningful much longer. Same idea,
  # tuned to the period.
  MULTIPLIER_AT = 3.0

  # The ransack keys the Search tab exposes, in the order the summary lists
  # them, mapped to the label the chip shows. Keyed by the exact `q[...]` name
  # so a chip's remove-link can drop that one key and keep the rest.
  #
  # The value resolver takes the raw param and returns something readable: an
  # id is meaningless in a chip, so the record's name is looked up. A key whose
  # resolver returns nil renders no chip rather than an empty one.
  SEARCH_FILTERS = {
    'id_eq'                            => 'Voucher',
    'bill_no_eq'                       => 'Bill / PO',
    'purchase_sale_items_product_id_eq' => 'Product',
    'purchase_sale_items_item_id_eq'   => 'Item',
    'sys_user_id_eq'                   => 'Customer',
    'sys_user_user_group_eq'           => 'User type',
    'account_id_eq'                    => 'Account',
    'staff_id_eq'                      => 'Loader',
    'user_name_eq'                     => 'Created by',
    'created_at_gteq'                  => 'From',
    'created_at_lteq'                  => 'To'
  }.freeze

  # Taxi Search exposes phone, name-on-voucher, and tour-date bounds on top of
  # the POS keys; chip labels match that form (Company vs Customer, etc.).
  TAXI_SEARCH_FILTERS = SEARCH_FILTERS.merge(
    'sys_user_id_eq' => 'Company',
    'job_no_cont' => 'Phone',
    'l_c_cont' => 'Customer',
    'purchase_sale_items_expiry_date_gteq' => 'Tour from',
    'purchase_sale_items_expiry_date_lteq' => 'Tour to'
  ).freeze

  TAXI_ROUTE_LINE_SEARCH_FILTERS = {
    TaxiRouteLineFields::RANSACK_PAYMENT_TYPE => 'Payment type',
    TaxiRouteLineFields::RANSACK_DRIVER_STAFF => 'Driver',
    TaxiRouteLineFields::RANSACK_PAYMENT_STATUS => 'Payment status'
  }.freeze

  # Describes every filter currently applied, so the Search tab can show what
  # is narrowing the table without the reader re-reading ten controls.
  #
  # Returns [{key:, label:, value:, remove_params:}] — remove_params is the
  # full params hash minus that one key, ready for url_for, so a chip's × drops
  # exactly one filter and preserves the rest (including `sale` and `date`).
  def sale_of_day_taxi_active_filters(query_params, routes_list: false)
    filters = TAXI_SEARCH_FILTERS
    filters = filters.merge(TAXI_ROUTE_LINE_SEARCH_FILTERS) if routes_list
    sale_of_day_active_filters(query_params, filters: filters)
  end

  def sale_of_day_active_filters(query_params, filters: SEARCH_FILTERS)
    # params[:q] arrives as unpermitted ActionController::Parameters, whose
    # #to_h raises. Permit exactly the keys this summary knows how to describe,
    # which also means an unexpected ransack key can never be reflected back
    # into a chip's URL.
    filter_keys = filters.keys
    q =
      if query_params.respond_to?(:permit)
        query_params.permit(*filter_keys).to_h
      else
        (query_params || {}).to_h.stringify_keys.slice(*filter_keys)
      end

    filters.filter_map do |key, label|
      raw = q[key]
      next if raw.blank?

      value = sale_of_day_filter_value(key, raw)
      next if value.blank?

      { key: key, label: label, value: value,
        remove_params: sale_of_day_normalised_query(q.except(key)) }
    end
  end

  # The controller widens created_at_lteq to end_of_day in place, so by render
  # time params[:q] holds "2026-08-31 23:59:59 +0500". Carrying that into a
  # chip's remove-link works but produces an ugly URL that looks wrong when
  # bookmarked or shared. Narrow the date bounds back to plain dates.
  DATE_BOUNDS = %w[
    created_at_gteq created_at_lteq
    purchase_sale_items_expiry_date_gteq purchase_sale_items_expiry_date_lteq
  ].freeze

  # Renders a ransack date bound back into the field it came from as a plain
  # date, undoing the controller's beginning_of_day / end_of_day widening.
  # Blank stays blank so the placeholder shows.
  def sale_of_day_date_bound(value)
    return nil if value.blank?

    Date.parse(value.to_s).to_s
  rescue ArgumentError, TypeError
    value
  end

  def sale_of_day_normalised_query(query)
    query.to_h do |key, value|
      next [key, value] unless DATE_BOUNDS.include?(key)

      [key, (Date.parse(value.to_s).to_s rescue value)]
    end
  end

  # An id in a chip tells the reader nothing, so ids resolve to names. Each
  # lookup is guarded: a filter can outlive the record it points at (a deleted
  # customer, a merged account), and a chip is not worth a 500.
  def sale_of_day_filter_value(key, raw)
    case key
    when 'purchase_sale_items_product_id_eq' then Product.find_by(id: raw)&.title
    when 'purchase_sale_items_item_id_eq'    then Item.find_by(id: raw)&.title
    when 'sys_user_id_eq'                    then SysUser.find_by(id: raw)&.name
    when 'account_id_eq'                     then Account.find_by(id: raw)&.title
    when 'staff_id_eq'                       then Staff.find_by(id: raw)&.name
    when 'taxi_driver_staff_id_eq'           then Staff.find_by(id: raw)&.name
    when 'created_at_gteq', 'created_at_lteq',
         'purchase_sale_items_expiry_date_gteq', 'purchase_sale_items_expiry_date_lteq'
      # The controller rewrites created_at_lteq to end_of_day before the view
      # renders, so the raw value reaches us as "2026-08-31 23:59:59 +0500".
      # The chip states the day the user chose, not the timestamp we widened it
      # to. Unparseable input falls through to `raw` rather than blanking.
      (Date.parse(raw.to_s).strftime('%-d %b %Y') rescue nil)
    else raw
    end || raw
  end

  def sale_of_day_change(previous, current)
    return tag.span('new', class: 'ss-delta ss-delta--flat') if previous.to_f.zero?
    return tag.span('—', class: 'ss-delta ss-delta--flat') if current.to_f.zero?

    ratio = current.to_f / previous.to_f

    if ratio >= MULTIPLIER_AT
      tag.span(class: 'ss-delta ss-delta--up') do
        concat(sales_caret(true))
        concat("×#{number_with_precision(ratio, precision: ratio >= 10 ? 0 : 1)}")
      end
    else
      sales_delta_tag(sales_growth(previous, current))
    end
  end
end
