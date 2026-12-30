class PosSetting < ApplicationRecord
  belongs_to :account
  has_many_attached :logo_images
  has_many_attached :footer_images
  has_many_attached :images
  validates :name, presence: true, uniqueness: { case_sensitive: false }
  enum sys_type: %i[POS batamega batha industry MobileShop HousingScheme FastFood Draw CustomClear Factory ColdStorage Dealer SaleMan Tower Taxi PhoneShop OilStation]
  has_paper_trail ignore: [:updated_at]

  PLACEMENT_OPTIONS = {
    logo_left_text_center: 'img-left-text-center',
    logo_right_text_center: 'img-right-text-center',
    logo_disable_text_center: 'logo_disable_text_center',
    logo_center_text_disable: 'logo_center_text_disable'
  }.freeze

  FOOTER_PLACEMENT_OPTIONS = {
    center: 'center',
    left: 'left',
    right: 'right'
  }.freeze

  # Brand identity (Settings → Branding). Colour and tagline live as keys in
  # the extra_settings JSON rather than their own columns: pos_settings exists
  # once per tenant database, and a column migration would have to land on
  # every tenant before any page reading it could render. The Branding pane
  # edits these keys; the Advanced textarea shows extra_settings WITHOUT them
  # (extra_settings_without_brand) so the two editors never fight.
  BRAND_KEYS = %w[brand_color brand_tagline].freeze
  PDF_FOOTER_LINE_KEYS = %w[pdf_footer_left pdf_footer_center pdf_footer_right].freeze
  PDF_FOOTER_LINE_MAX = 240
  # Keys only their own screens edit, left out of the Advanced textarea and
  # kept on its save: the brand keys, and the sales / purchase history limits
  # (HistoryLimits::KEY), which only a super admin may change -- an admin can
  # save System Settings, and must not lift their own limit through the box.
  MANAGED_KEYS = (BRAND_KEYS + PDF_FOOTER_LINE_KEYS + %w[history_limits]).freeze
  BRAND_COLOR_FORMAT = /\A#\h{6}\z/
  BRAND_TAGLINE_MAX = 80

  # Offered as one-click swatches. Any other hex can still be typed.
  BRAND_PALETTE = {
    'Royal'    => '#2563eb',
    'Navy'     => '#0f1d59',
    'Teal'     => '#0d9488',
    'Emerald'  => '#059669',
    'Crimson'  => '#dc2626',
    'Amber'    => '#d97706',
    'Violet'   => '#7c3aed',
    'Graphite' => '#334155'
  }.freeze

  # Voucher codes (Settings -> Voucher Codes): a prefix per document, kept in
  # voucher_prefixes, makes that document's new records "SI-0001" (VoucherCode).
  # The keys are VoucherCode#voucher_code_document. A column rather than a key
  # in extra_settings, which the Advanced textarea rewrites on every save.
  # `group` is the heading the settings pane lists it under.
  VOUCHER_CODE_DOCUMENTS = {
    'sale'                => { label: 'Sales invoices',                example: 'SI', group: 'Sales & purchases' },
    'sale_return'         => { label: 'Sale returns',                  example: 'SR', group: 'Sales & purchases' },
    'sale_order'          => { label: 'Sale orders',                   example: 'SO', group: 'Sales & purchases' },
    'sale_settlement'     => { label: 'Sale damage / settlements',     example: 'SD', group: 'Sales & purchases' },
    'purchase'            => { label: 'Purchases',                     example: 'PI', group: 'Sales & purchases' },
    'purchase_return'     => { label: 'Purchase returns',              example: 'PR', group: 'Sales & purchases' },
    'purchase_order'      => { label: 'Purchase orders',               example: 'PO', group: 'Sales & purchases' },
    'purchase_settlement' => { label: 'Purchase damage / settlements', example: 'PD', group: 'Sales & purchases' },
    'payment'             => { label: 'Transactions / transfers',      example: 'PV', group: 'Money & stock' },
    'ledger_book'         => { label: 'User ledger entries',           example: 'UL', group: 'Money & stock' },
    'staff_ledger_book'   => { label: 'Staff ledger entries',          example: 'SL', group: 'Money & stock' },
    'expense_voucher'     => { label: 'Expense vouchers',              example: 'EV', group: 'Money & stock' },
    'expense'             => { label: 'Expenses',                      example: 'EX', group: 'Money & stock' },
    'stock_transfer'      => { label: 'Stock transfers',               example: 'ST', group: 'Money & stock' }
  }.freeze
  VOUCHER_PREFIX_FORMAT = %r{\A[A-Za-z0-9][A-Za-z0-9/-]*\z}
  VOUCHER_PREFIX_MAX = 10

  validate :voucher_prefixes_usable

  # The name the business goes by. display_name is optional; name is required.
  def brand_name
    display_name.presence || name
  end

  def brand_tagline
    brand_settings['brand_tagline'].to_s.strip.presence
  end

  # nil when unset or malformed, so callers fall back to the app's own brand.
  def brand_color
    color = brand_settings['brand_color'].to_s.strip
    color.match?(BRAND_COLOR_FORMAT) ? color.downcase : nil
  end

  # Readable text on the brand colour: whichever of white / ink contrasts more
  # (WCAG relative luminance). Mirrored in settings_workspace.js for the preview.
  def brand_on_color
    return '#ffffff' unless brand_color

    lum = luminance(hex_to_rgb(brand_color))
    (1.05 / (lum + 0.05)) >= ((lum + 0.05) / 0.05) ? '#ffffff' : '#0f172a'
  end

  # The app's colour scheme derived from the brand colour, for
  # layouts/shared/_brand_theme. nil when no brand colour is set (the app keeps
  # its own blue). The picked colour is adjusted only as far as contrast needs:
  #   light: darkened until white text on it, and it as text on white, reach
  #          4.5:1 (the solid accent is both a button fill and a link colour);
  #   dark:  lightened until it reaches 4.5:1 on the dark card (#141d33), the
  #          same job #5b8cf7 does for the default blue.
  # Tints and gradients are mixed in Ruby rather than with CSS color-mix so the
  # emitted values are plain hexes, identical in every browser.
  DARK_CARD = '#141d33'

  def brand_theme
    return nil unless brand_color

    base  = hex_to_rgb(brand_color)
    light = base
    light = mix_rgb(light, [0, 0, 0], 0.06) while contrast(light, [255, 255, 255]) < 4.5
    dark  = base
    dark  = mix_rgb(dark, [255, 255, 255], 0.06) while contrast(dark, hex_to_rgb(DARK_CARD)) < 4.5

    {
      light: {
        accent:      rgb_to_hex(light),
        accent_400:  rgb_to_hex(mix_rgb(light, [255, 255, 255], 0.2)),
        accent_soft: rgb_to_hex(mix_rgb(light, [255, 255, 255], 0.93)),
        grad_from:   rgb_to_hex(mix_rgb(light, [0, 0, 0], 0.45))
      },
      dark: {
        accent:      rgb_to_hex(dark),
        accent_400:  rgb_to_hex(mix_rgb(dark, [255, 255, 255], 0.25)),
        accent_soft: "rgba(#{dark.map(&:round).join(', ')}, 0.14)",
        grad_from:   rgb_to_hex(mix_rgb(dark, [0, 0, 0], 0.3))
      }
    }
  end

  # Up to two letters for the monogram shown when there is no logo.
  def brand_initials
    words = brand_name.to_s.scan(/[[:alnum:]]+/)
    letters = words.size > 1 ? words.first(2).map { |w| w[0] } : [words.first.to_s[0, 2]]
    letters.join.upcase.presence || '?'
  end

  # The logo every PDF layout prints (they all read logo_images.first), so the
  # app shows the same one. Memoised: the topbar and favicon both ask per page.
  def brand_logo
    return @brand_logo if defined?(@brand_logo)

    @brand_logo = persisted? ? logo_images.first : nil
  end

  def extra_settings_without_brand
    extra_settings.is_a?(Hash) ? extra_settings.except(*MANAGED_KEYS) : extra_settings
  end

  # The MANAGED_KEYS values, carried over a System Settings save.
  def managed_settings
    extra_settings.is_a?(Hash) ? extra_settings.slice(*MANAGED_KEYS) : {}
  end

  def brand_settings
    extra_settings.is_a?(Hash) ? extra_settings.slice(*BRAND_KEYS) : {}
  end

  def pdf_footer_left
    footer_line_from_extra('pdf_footer_left')
  end

  def pdf_footer_center
    footer_line_from_extra('pdf_footer_center')
  end

  def pdf_footer_right
    footer_line_from_extra('pdf_footer_right')
  end

  def pdf_footer_three_column?
    pdf_footer_left.present? || pdf_footer_center.present? || pdf_footer_right.present?
  end

  # Returns the next DS (Delivery Slip) reference_no based on ds_prefix.
  # e.g. with ds_prefix "DS-DM" and last reference_no "DS-DM-0002" => "DS-DM-0003".
  # Returns nil when ds_prefix is blank.
  def next_ds_no
    return nil if ds_prefix.blank?

    prefix = ds_prefix.strip
    # Numbers are stored as "<prefix>-<digits>"; find the highest used so far.
    last_no = VoucherQuery.headers
                .flat_map { |bills| bills.where("reference_no LIKE ?", "#{prefix}-%").pluck(:reference_no) }
                .map { |ref| ref.to_s[/\A#{Regexp.escape(prefix)}-(\d+)\z/, 1] }
                .compact
                .map(&:to_i)
                .max || 0

    width = [last_no.to_s.length, 4].max
    "#{prefix}-#{(last_no + 1).to_s.rjust(width, '0')}"
  end

  # A plain hash of the prefixes in use, however the form typed them: the code
  # adds its own "-", and a blank one means that document takes no code.
  def voucher_prefixes=(prefixes)
    cleaned = prefixes.to_h.transform_values { |prefix| prefix.to_s.strip.sub(%r{[-/\s]+\z}, '') }
    super(cleaned.compact_blank)
  end

  def voucher_prefix(document)
    voucher_prefixes.to_h[document.to_s].presence
  end

  # Takes the document's next number and returns its code, nil with no prefix.
  # A voucher being saved calls this; see VoucherCodeCounter.next_number.
  def issue_voucher_code(document)
    prefix = voucher_prefix(document)
    voucher_code(prefix, VoucherCodeCounter.next_number(document)) if prefix
  end

  # The code the document's next record would get, without taking the number.
  def next_voucher_code(document)
    prefix = voucher_prefix(document)
    voucher_code(prefix, VoucherCodeCounter.current_number(document) + 1) if prefix
  end

  def per_marla_size
    result = 225
    if extra_settings.present?
      result =  extra_settings["marla_size"].present? ? extra_settings["marla_size"].to_f : result
    end
    return result
  end

  def in_Ward_note
    result = "Please verify your product and InWard Stock.  After leaving the Store Gate, "+name.to_s+" will not be responsible."
    if extra_settings.present?
      result =  extra_settings["InWardNote"].present? ? extra_settings["InWardNote"] : result
    end
    return result
  end
  
  def out_Ward_note
    result = "Please verify your product and paying total bill.  After leaving the Store Gate, "+name.to_s+" will not be responsible."
    if extra_settings.present?
      result =  extra_settings["OutWardNote"].present? ? extra_settings["OutWardNote"] : result
    end
    return result
  end

  private

  # At least 4 digits, as next_ds_no pads them.
  def voucher_code(prefix, number)
    "#{prefix}-#{number.to_s.rjust(4, '0')}"
  end

  # Every prefix different, or two documents could print the same code.
  def voucher_prefixes_usable
    prefixes = voucher_prefixes.to_h.values
    bad = prefixes.reject { |prefix| prefix.match?(VOUCHER_PREFIX_FORMAT) && prefix.length <= VOUCHER_PREFIX_MAX }
    if bad.any?
      errors.add(:voucher_prefixes, "#{bad.first} can only use letters, digits, - and /, " \
                                    "up to #{VOUCHER_PREFIX_MAX} characters")
    end
    repeated = prefixes.group_by(&:downcase).values.find { |same| same.size > 1 }
    errors.add(:voucher_prefixes, "#{repeated.first} is set for two documents") if repeated
  end

  # Colour helpers for brand_theme / brand_on_color. RGB as [r, g, b] 0-255.
  def hex_to_rgb(hex)
    hex.delete('#').scan(/../).map(&:hex)
  end

  def rgb_to_hex(rgb)
    format('#%02x%02x%02x', *rgb.map { |c| c.round.clamp(0, 255) })
  end

  # amount 0..1 of `other` blended into `rgb`.
  def mix_rgb(rgb, other, amount)
    rgb.zip(other).map { |a, b| a + (b - a) * amount }
  end

  def luminance(rgb)
    r, g, b = rgb.map do |v|
      c = v / 255.0
      c <= 0.03928 ? c / 12.92 : ((c + 0.055) / 1.055)**2.4
    end
    0.2126 * r + 0.7152 * g + 0.0722 * b
  end

  def contrast(a, b)
    la, lb = luminance(a), luminance(b)
    (([la, lb].max + 0.05) / ([la, lb].min + 0.05))
  end

  def footer_line_from_extra(key)
    return '' unless extra_settings.is_a?(Hash)

    extra_settings[key].to_s.strip
  end
  private :footer_line_from_extra
end
