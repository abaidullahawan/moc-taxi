# frozen_string_literal: true

# Formatting shared by the restaurant screens and printed tickets.
module RestaurantHelper
  def rst_money(value)
    number_with_precision(value.to_d, precision: 2, delimiter: ',')
  end

  def rst_qty(value)
    number_with_precision(value.to_d, precision: 3, strip_insignificant_zeros: true)
  end

  # "12 min", "2 h 05 m", "9 d 21 h": how long since time. The floor and kitchen keep it
  # current in the browser (restaurant.js, [data-rst-since]).
  def rst_elapsed(time)
    rst_duration(Time.current - time)
  end

  # A length of time, in seconds, the way rst_elapsed shows it.
  def rst_duration(seconds)
    minutes = (seconds / 60).floor.clamp(0..)
    return "#{minutes} min" if minutes < 60
    return format('%<h>d h %<m>02d m', h: minutes / 60, m: minutes % 60) if minutes < 24 * 60

    format('%<d>d d %<h>d h', d: minutes / 1440, h: minutes % 1440 / 60)
  end

  # A dish's photo (Product#profile_image, uploaded on the product form) as a
  # cropped thumbnail, or nil when it has none -- the menu then draws
  # rst_dish_art instead. A blob on a storage service this environment cannot
  # reach still gets a URL; the <img> drops itself on error (onerror below) so
  # the art behind it shows.
  def rst_dish_photo_url(product, size: [480, 360])
    image = product.profile_image
    return unless image.attached? && image.variable?

    url_for(image.variant(resize_to_fill: size))
  rescue StandardError
    nil
  end

  # The shop's logo for the printed receipt: the first of the settings'
  # logo images (PosSetting#logo_images, the same one the invoices print), or
  # nil when there is none or its storage is out of reach here.
  def rst_receipt_logo_url(pos_setting)
    image = pos_setting&.logo_images&.first
    return unless image

    url_for(image)
  rescue StandardError
    nil
  end

  # The receipt's QR code, as inline SVG: the settings' website, printed only
  # when QR codes are on (PosSetting#is_qr) -- the same rule as the invoices
  # (VoucherPersistence#invoice_qr_svg_base64).
  def rst_receipt_qr_svg(pos_setting)
    return unless pos_setting&.is_qr.present? && pos_setting.website.present?

    require 'rqrcode'
    RQRCode::QRCode.new(pos_setting.website.strip)
                   .as_svg(color: '000', shape_rendering: 'crispEdges', module_size: 4,
                           standalone: true, use_path: true, viewbox: true)
                   .html_safe
  rescue StandardError
    nil
  end

  # The art a dish without a photo gets: a gradient in its category's hue with
  # the dish's initials, so a menu of photo-less dishes still reads by category.
  def rst_dish_art_style(product)
    "--rst-hue: #{(product.product_category_id.to_i * 47 + 12) % 360}"
  end

  def rst_dish_initials(product)
    product.title.to_s.split.first(2).map { |word| word[0] }.join.upcase
  end

  def rst_dish_image(product, size: [480, 360], css: 'rst-dish-img')
    url = rst_dish_photo_url(product, size: size)
    content_tag(:span, class: "#{css} rst-dish-art", style: rst_dish_art_style(product), aria: { hidden: true }) do
      safe_join([content_tag(:span, rst_dish_initials(product), class: 'rst-dish-initials'),
                 (tag.img(src: url, alt: '', loading: 'lazy', decoding: 'async', onerror: 'this.remove()') if url)].compact)
    end
  end

  # The reports' tabs (Restaurant::ReportsController actions), in order.
  RST_REPORTS = [
    ['All reports', 'show', 'fa-table-cells-large'], ['Sales summary', 'sales', 'fa-chart-column'], ['Bills', 'bills', 'fa-receipt'],
    ['Dishes', 'dishes', 'fa-bowl-food'], ['Waiters', 'waiters', 'fa-user-tie'], ['Payments', 'payments', 'fa-wallet'],
    ['Tables', 'tables', 'fa-chair'], ['Cancelled & removed', 'losses', 'fa-ban'], ['Staff hours', 'staff_hours', 'fa-user-clock']
  ].freeze

  # A report's address for period, so the period carries from one report to
  # the next: ?range= for a preset, ?from=&to= for a custom one, ?opening= for
  # one opening of the restaurant.
  def rst_report_path(action, period, **extra)
    query = if period.opening&.persisted? then { opening: period.opening.id }
            elsif period.key == 'custom' then { from: period.from.iso8601, to: period.to.iso8601 }
            else { range: period.key }
            end.merge(extra.compact)
    action.to_s == 'show' ? restaurant_report_path(query) : public_send("#{action}_restaurant_report_path", query)
  end

  # A report figure's change against the period before (Restaurant::Report),
  # as an arrow and a percentage. good: :up colours a rise green and a fall
  # red; good: nil leaves both neutral (a discount going up is not news).
  def rst_delta(now, before, against:, good: :up)
    now = now.to_d
    before = before.to_d
    return content_tag(:span, "No change vs #{against}", class: 'rst-delta') if now == before
    return content_tag(:span, "New vs #{against}", class: "rst-delta#{' is-good' if good}") if before.zero?

    pct = ((now - before) / before.abs * 100).round
    up = now > before
    tone = good ? (up ? ' is-good' : ' is-bad') : ''
    content_tag(:span, class: "rst-delta#{tone}") do
      safe_join([content_tag(:i, '', class: "fas #{up ? 'fa-arrow-up' : 'fa-arrow-down'}", aria: { hidden: true }),
                 " #{pct.abs}% vs #{against}"])
    end
  end

  # The top of a chart's value axis: the first of 1, 2, 2.5, 5, 10 x a power
  # of ten at or above the largest value, so the ticks are round numbers.
  def rst_axis_max(value)
    value = value.to_f
    return 1 if value <= 0

    magnitude = 10**Math.log10(value).floor
    [1, 2, 2.5, 5, 10].map { |step| step * magnitude }.find { |top| top >= value }
  end

  # An axis tick: in full under 10,000, compact above (12K, 1.5M).
  def rst_tick(value)
    value = value.to_f
    return number_with_delimiter(value.round) if value < 10_000
    return "#{number_with_precision(value / 1000, precision: 1, strip_insignificant_zeros: true)}K" if value < 1_000_000

    "#{number_with_precision(value / 1_000_000, precision: 1, strip_insignificant_zeros: true)}M"
  end

  # A line's kitchen status in plain words, for the order screen and the board.
  KITCHEN_LABELS = { 'pending' => 'New', 'sent' => 'In kitchen', 'preparing' => 'Cooking', 'ready' => 'Ready',
                     'served' => 'Served', 'void' => 'Removed' }.freeze

  def rst_kitchen_label(status)
    KITCHEN_LABELS.fetch(status.to_s, status.to_s.humanize)
  end

  def rst_charge_label(kind, value)
    return nil if value.to_d.zero?

    kind.to_s == 'percent' ? "#{rst_qty(value)}%" : rst_money(value)
  end

  # The restaurant section of the sidebar: on a FastFood company only. It used
  # to show for any developer login, or wherever the module had been switched
  # on, which put it on Mobile Shop and every other company type too.
  def restaurant_sidebar?
    return false unless check_is_hidden_by_module('restaurant')

    @pos_setting&.sys_type == 'FastFood'
  end
end
