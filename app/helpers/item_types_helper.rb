module ItemTypesHelper
  # Bootstrap Icons — FA5 SVG pack shows missing "?" for unknown icons.
  ITEM_TYPE_MENU_FALLBACK_ICONS = %w[
    bi-grid-fill
    bi-collection-fill
    bi-layers-fill
    bi-bookmark-fill
    bi-tag-fill
    bi-box-seam-fill
  ].freeze

  ITEM_TYPE_MENU_ICON_RULES = [
    [/restaurant|resturant|fast.?food|food|cafe|canteen|kitchen/, %w[bi-shop bi-shop-window bi-bag-fill bi-basket2-fill]],
    [/full|complete|whole/, %w[bi-circle-fill bi-square-fill bi-hexagon-fill]],
    [/half|1\/2/, %w[bi-circle-half bi-pie-chart-fill bi-brightness-alt-high-fill]],
    [/drink|beverage|juice|tea|coffee/, %w[bi-cup-straw bi-cup-hot-fill bi-cup-hot]],
    [/dessert|sweet|cake|ice.?cream/, %w[bi-cake2-fill bi-cake2 bi-heart-fill]],
    [/bbq|grill|sajji|roast/, %w[bi-fire bi-brightness-high-fill bi-sun-fill]],
    [/soup|starter|appetizer/, %w[bi-cup-hot bi-cup-fill bi-droplet-fill]],
    [/rice|biryani|pulao/, %w[bi-grid-3x3-gap-fill bi-layers-fill bi-grid-fill]],
    [/chicken|mutton|beef|meat|karahi/, %w[bi-lightning-charge-fill bi-award-fill bi-bookmark-heart-fill]],
    [/special|vip|premium/, %w[bi-stars bi-award-fill bi-bookmark-star-fill]],
    [/combo|deal|offer/, %w[bi-tags-fill bi-tag-fill bi-percent]]
  ].freeze

  def item_type_menu_icon(item_type)
    title = item_type.title.to_s.downcase
    icons = ITEM_TYPE_MENU_ICON_RULES.find { |pattern, _| title.match?(pattern) }&.last
    icons ||= ITEM_TYPE_MENU_FALLBACK_ICONS
    icon = icons[item_type.id.to_i % icons.length]
    tag.i(class: "bi #{icon}", 'aria-hidden': true)
  end

  def get_data_for_item_types_csv
    temp = []
    @item_types.each do |item_type|
      temp.push([item_type.id, item_type.title, item_type.code, item_type.comment])
    end
    temp
  end
end
