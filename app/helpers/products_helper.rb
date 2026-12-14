module ProductsHelper
  # Use Bootstrap Icons (app CDN). Font Awesome 5 SVG pack shows a "?" / "!"
  # placeholder for any icon not in solid.js — so avoid FA menu icons here.
  PRODUCT_MENU_FALLBACK_ICONS = %w[
    bi-basket2
    bi-bag
    bi-cart3
    bi-box-seam
    bi-tag
    bi-stars
    bi-shop
    bi-receipt
  ].freeze

  PRODUCT_MENU_ICON_RULES = [
    [/soup|broth|yakhni/, %w[bi-cup-hot bi-cup-hot-fill bi-cup bi-cup-fill]],
    [/biryani|pulao|pilaf|rice|kabli|tahiri/, %w[bi-grid-3x3-gap-fill bi-grid-3x3-gap bi-layers-fill bi-layers]],
    [/sajji|roast|bbq|barbecue|grill/, %w[bi-fire bi-brightness-high-fill bi-sun-fill bi-lightning-charge]],
    [/burger|patty/, %w[bi-basket2-fill bi-basket-fill bi-bag-fill]],
    [/pizza/, %w[bi-pie-chart-fill bi-pie-chart bi-circle-half]],
    [/sandwich|wrap|shawarma|roll/, %w[bi-egg-fried bi-egg bi-egg-fill]],
    [/salad|raita|chutney/, %w[bi-flower1 bi-flower2 bi-flower3]],
    [/juice|drink|shake|smoothie|lassi|mocktail|soda|cold.?drink/, %w[bi-cup-straw bi-droplet-fill bi-droplet bi-water]],
    [/tea|chai|coffee|cappuccino|espresso/, %w[bi-cup-hot-fill bi-cup-hot bi-cup-fill]],
    [/ice.?cream|kulfi|dessert|sweet|halwa|custard|falooda|cake/, %w[bi-cake2 bi-cake2-fill bi-cake bi-cake-fill]],
    [/fish|prawn|shrimp|seafood/, %w[bi-water bi-droplet-half bi-tsunami]],
    [/pasta|noodle|chowmein|macaroni|spaghetti/, %w[bi-bezier2 bi-bezier bi-hypnotize]],
    [/egg/, %w[bi-egg-fried bi-egg bi-egg-fill]],
    [/fries|chips|nugget/, %w[bi-basket bi-basket2 bi-bag]],
    [/karahi|handi|namkeen|shanwari/, %w[bi-fire bi-thermometer-half bi-brightness-high-fill bi-lightning-charge-fill]],
    [/chicken|mutton|beef|kebab|tikka|seekh|meat|nali|bone|fill/, %w[bi-lightning-charge-fill bi-heart-fill bi-award-fill bi-bookmark-heart-fill]]
  ].freeze

  # A unit cost or price as the product screens show it: up to 4 decimals
  # (12.9244, 75.0). Purchases average the cost, and a cost cut to 2
  # decimals hid the rest from a calculator: 220 x 12.92 is 2,842.40, but the
  # stock is worth 220 x 12.9244 = 2,843.37. The totals beside it are
  # Product.stock_value of the saved cost, so Cost x Stock is Total cost.
  def product_unit_price(value)
    return if value.nil?

    number_with_delimiter(product_unit_value(value))
  end

  # Through BigDecimal, so a float does not round on its binary tail.
  def product_unit_value(value)
    BigDecimal(value.to_f.to_s).round(4).to_f
  end

  # The hover cards on the products list (data-crm-breakdown, read by
  # crm_scaffold.js): what made up a product's In (purchase side) or Out (sale
  # side) figure, given its ProductStockMovement::Figures and :in or :out.
  # Each row shows what it does to the total, so returns and damage read as
  # minus figures.
  def product_movement_card(figures, side)
    rows = figures.rows(side).map do |source, quantity|
      if source.counted?
        { label: source.label, value: product_stock_qty(source.contribution(quantity)) }
      else
        # Listed beside its side's returns, but never part of the total.
        { label: source.label, value: product_stock_qty(quantity), muted: true,
          note: 'Written off, not back in stock · not counted' }
      end
    end
    # The buffer is one figure, counted on the In side; the Out card names it
    # too, so both cards list the same rows.
    if side == :out
      buffer = figures[:buffer]
      rows << { label: 'Buffer', value: product_stock_qty(0), muted: true,
                note: (buffer.abs >= ProductStockMovement::EPSILON ? "#{product_stock_qty(buffer)} counted under In" : nil) }.compact
    end

    {
      title: side == :in ? 'Stock in (purchase side)' : 'Stock out (sale side)',
      rows: rows,
      total: { label: side == :in ? 'Total in' : 'Total out',
               value: product_stock_qty(side == :in ? figures.in_total : figures.out_total) }
    }
  end

  # The card on a mismatched Stock cell: what the vouchers say against what is
  # recorded.
  def product_stock_check_card(figures)
    {
      title: 'Stock mismatch',
      rows: [
        { label: 'Total in', value: product_stock_qty(figures.in_total) },
        { label: 'Total out', value: product_stock_qty(figures.out_total) },
        { label: 'Should be (in − out)', value: product_stock_qty(figures.expected) },
        { label: 'Recorded stock', value: product_stock_qty(figures.stock) }
      ],
      total: { label: figures.difference.positive? ? 'Stock is higher by' : 'Stock is lower by',
               value: product_stock_qty(figures.difference.abs) }
    }
  end

  # The card of a product tracked by serial whose serials in stock (the
  # warranty pages' Remaining, SerialNumber.in_stock_counts) are not its
  # recorded stock: the products list's Serial cell and the Remaining card.
  def serial_stock_check_card(in_stock, stock)
    difference = in_stock - stock.to_f
    {
      title: 'Serials do not match stock',
      rows: [
        { label: 'Serials in stock', value: number_with_delimiter(in_stock), note: 'all dates' },
        { label: 'Recorded stock', value: product_stock_qty(stock) }
      ],
      total: { label: difference.positive? ? 'More serials than stock by' : 'Fewer serials than stock by',
               value: product_stock_qty(difference.abs) }
    }
  end

  # Whether a tracked product's serials in stock differ from its stock.
  def serial_stock_off?(in_stock, stock)
    (in_stock.to_f - stock.to_f).abs >= ProductStockMovement::EPSILON
  end

  # A product's or item's stock in each branch (BranchStock.breakdown), and
  # the total: the Stock cell's card with two or more branches.
  def branch_stock_card(by_branch, total)
    {
      title: 'Stock by branch',
      rows: by_branch.map do |branch, qty|
        { label: branch.title, value: product_stock_qty(qty), muted: qty.abs < BranchStock::EPSILON,
          note: (branch.main? ? 'Main branch' : (branch.deleted? || !branch.active ? 'Closed' : nil)) }.compact
      end,
      total: { label: 'All branches', value: product_stock_qty(total) }
    }
  end

  # A quantity as the list prints its stock (no "-0.0" from float sums).
  def product_stock_qty(value)
    value = value.to_f.round(2)
    number_with_delimiter(value.zero? ? 0.0 : value)
  end

  def product_menu_icon(product)
    title = product.title.to_s.downcase
    icons = PRODUCT_MENU_ICON_RULES.find { |pattern, _| title.match?(pattern) }&.last
    icons ||= PRODUCT_MENU_FALLBACK_ICONS
    icon = icons[product.id.to_i % icons.length]
    tag.i(class: "bi #{icon}", 'aria-hidden': true)
  end
end
