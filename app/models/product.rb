class Product < ApplicationRecord
  acts_as_paranoid
  belongs_to :product_category
  has_many :chart_of_account_links, as: :chartable
  belongs_to :product_sub_category, optional: true
  belongs_to :raw_product, optional: true
  belongs_to :product_group, optional: true
  belongs_to :item_type
  has_one :product
  has_one :staff_deal
  has_many :links, as: :linkable
  has_many :order_items
  has_many :orders, through: :order_items
  has_many :sale_order_items
  has_many :purchase_order_items
  has_many :sale_orders, through: :sale_order_items
  has_many :purchase_orders, through: :purchase_order_items
  has_many :purchase_sale_items
  has_many :marker
  has_many :serial_numbers, dependent: :destroy
  has_many :warranties_in, class_name: 'WarrantyIn', dependent: :delete_all
  has_many :warranties_out, class_name: 'WarrantyOut', dependent: :delete_all
  accepts_nested_attributes_for :links, reject_if: :all_blank, allow_destroy: true
  has_many :product_warranties
  enum purchase_type: %i[Local Import]
  enum product_type: %i[product raw_product]
  enum purchase_unit: %i[Piece Pack]
  enum acquire_type: %i[Outsource Manifacring]
  enum currency: %i[RS USD EURO SAR]
  # No `plot_status` column exists on most tenant databases - this enum is only
  # ever read as a constant map (Product.plot_statuses) by the hscheme/tower/draw
  # product filters, which store their value in `size_6_in`. Rails 7.1 requires an
  # explicit attribute type for column-less enums, where 6.1 silently allowed them.
  # Same treatment as User#dealer_roles.
  attribute :plot_status, :integer
  enum plot_status: %i[Booked_Plot Open_Plot Secure_Plot Only_Booked_Plot Pending Cancel]
  has_many :product_stock_exchanges, foreign_key: 'product_recipient_id'
  # What each unit of a product tracked per unit (with_serial) is identified
  # by. 'imei' is for phones: the unit's identifier is its IMEI 1, checked as
  # one on purchase, with an optional IMEI 2, serial number and EID (see
  # Imei). NULL on rows made before this column existed, and the column itself
  # is missing on a tenant not migrated yet; both read as 'serial'.
  SERIAL_KINDS = { 'serial' => 'Serial number', 'imei' => 'IMEI (phones)' }.freeze
  validates :serial_kind, inclusion: { in: SERIAL_KINDS.keys }, allow_blank: true,
                          if: -> { has_attribute?(:serial_kind) }

  def imei?
    has_attribute?(:serial_kind) && serial_kind == 'imei'
  end

  # "IMEI" or "Serial", for a label or a message about this product's units.
  def serial_label
    imei? ? 'IMEI' : 'Serial'
  end

  validates_uniqueness_of :code
  validates_uniqueness_of :title, unless: :unique_field_for_user?
  has_one_attached :profile_image
  before_create :generate_guid
  before_save :round_sale_for_restaurant, if: :will_save_change_to_sale?

  # A restaurant's sale price is its menu price, charged in whole rupees: with
  # the module on, sale is rounded half up wherever it is written from (the
  # product form, a purchase line's sale price). Cost is left exact -- it is an
  # average (purchases, production runs). update_all (bulk price update) skips
  # this. Before, a menu price of 337.50 reached the order screen and the bill
  # and had to be rounded at the till.
  def round_sale_for_restaurant
    return if sale.blank? || sale.to_f == sale.to_f.round
    return unless Restaurant::Settings.for.enabled?

    self.sale = sale.to_d.round(0).to_f
  end
  has_paper_trail ignore: [:updated_at]
  include StockLoggable
  # Stock held per branch; products.stock stays the total.
  include BranchStocked
  # A product tracked by serial: no hand edits of its stock, and serials for
  # stock it is given with no invoice (the product form only).
  include ProductSerialStock
  has_many :serial_adjustments
  def category_title
    product_category&.title
  end

  # Form posts "Feet"; integer columns would cast that string to 0 (Piece).
  def quantity_type=(value)
    self[:quantity_type] = Item.coerce_quantity_type(value)
  end

  def weight_type=(value)
    self[:weight_type] = Item.coerce_weight_type(value)
  end

  # Inventory-settings unit (Piece, Weight, …). Same integer map as Item; no
  # enum here — purchase_unit already defines Piece? on this model.
  def quantity_type_title
    key = Item.quantity_types.key(self[:quantity_type])
    return unless key

    Item::QUANTITY_TYPE_LABELS.fetch(key, key.humanize)
  end
  # What the stock on hand is worth, at cost and at sale price — the products
  # list's Total cost / Total sale, its Stock value card and the With stock
  # export's CSV columns.
  def stock_cost_value
    Product.stock_value(stock, cost)
  end
  def stock_sale_value
    Product.stock_value(stock, sale)
  end
  # Stock x the saved unit price (all its decimals: purchases average the
  # cost to 12.9244), rounded to 2 decimals through BigDecimal so a float
  # product a hair under the half (1.005) does not round down.
  def self.stock_value(stock, unit_price)
    (BigDecimal(stock.to_f.to_s) * BigDecimal(unit_price.to_f.to_s)).round(2).to_f
  end
  # Housing plot states (products/index ?status=). A plot's order lines are in
  # sale_order_items / purchase_order_items since the order split, and its
  # invoice lines in the split voucher line tables since the voucher split; a
  # plot counts on either side, as it did on the single legacy tables.
  ORDER_LINE_MODELS   = %w[SaleOrderItem PurchaseOrderItem].freeze
  INVOICE_LINE_MODELS = %w[SaleItem PurchaseItem SaleReturnItem PurchaseReturnItem].freeze

  # Products on an order line (of an order in `status` — one or a list — or a
  # line in `line_status`, when given), as one OR-ed relation over both sides.
  # Only lines of live orders: an archived order keeps its lines, but books
  # nothing until it is restored.
  def self.on_order_lines(status: nil, line_status: nil)
    ORDER_LINE_MODELS.map(&:constantize).map { |line|
      header = line.reflect_on_all_associations(:belongs_to).find { |a| a.name.to_s.end_with?('_order') }
      lines = line.where.not(product_id: nil).where(header.foreign_key => header.klass.select(:id))
      lines = lines.where(status: line_status) if line_status
      if status
        lines = lines.joins(header.name).where(header.klass.table_name => { status: header.klass.statuses.values_at(*Array(status)) })
      end
      where(id: lines.select(:product_id))
    }.reduce(:or)
  end

  def self.on_invoice_lines
    INVOICE_LINE_MODELS.map(&:constantize).map { |line| where(id: line.where.not(product_id: nil).select(:product_id)) }.reduce(:or)
  end

  scope :booked_plot, -> { on_order_lines }
  scope :open_plot, -> { where.not(id: on_order_lines.select(:id)).or(on_order_lines(line_status: :open)) }
  scope :secure_plot, -> { on_invoice_lines }
  scope :only_booked_plot, -> { on_order_lines.where.not(id: on_invoice_lines.select(:id)) }
  scope :canceled_plot, -> { on_order_lines(status: 'Cancel') }
  scope :pending_plot, -> { on_order_lines(status: 'Pending') }
  scope :with_order_items, -> { on_order_lines }
  scope :without_order_items, -> { where.not(id: on_order_lines.select(:id)) }

  # The products list's stock tabs: stock agreeing (or not) with what the
  # vouchers moved in and out (see ProductStockMovement), and stock at zero.
  # The check is the company's (its total against its vouchers); reading only
  # some branches (+branch_ids+, public ids; nil = every branch) it lists just
  # the products those hold, as All records does (ProductStockMovement.held_sql).
  scope :stock_matching, lambda { |branch_ids = nil|
    where("#{ProductStockMovement.matching_sql} AND #{ProductStockMovement.held_sql(branch_ids)}")
  }
  scope :stock_mismatched, lambda { |branch_ids = nil|
    where("NOT (#{ProductStockMovement.matching_sql}) AND #{ProductStockMovement.held_sql(branch_ids)}")
  }
  # The stock ones read the stock in +branch_ids+ (public ids; nil = every
  # branch, the total), so a branch picked in the navbar lists what it holds.
  scope :zero_stock,       ->(branch_ids = nil) { where(ProductStockMovement.zero_sql(branch_ids)) }
  # Everything the Zero stock tab leaves out, negative stock included: the
  # products list's All records.
  scope :not_zero_stock,   ->(branch_ids = nil) { where("NOT (#{ProductStockMovement.zero_sql(branch_ids)})") }
  # Stock on hand: more than zero (negative stock is owed, not held).
  scope :in_stock, lambda { |branch_ids = nil|
    where("#{BranchStock.stock_sql(Product, branch_ids)} >= ?", ProductStockMovement::EPSILON)
  }

  # Most-moved first: the quantity on every invoice line of the product.
  def self.sort_by_stock
    moved = INVOICE_LINE_MODELS.map(&:constantize).map { |line|
      "(#{line.where("#{line.table_name}.product_id = products.id").select("COALESCE(SUM(#{line.table_name}.quantity), 0)").to_sql})"
    }.join(' + ')
    order(Arel.sql("#{moved} DESC"))
  end
  
  def generate_guid
    self.guid = SecureRandom.hex(6)
    generate_guid if Product.exists?(guid: guid)
  end

  private

  def unique_field_for_user?
    PosSetting.last.extra_settings.try(:[], 'product_uniq_ignore').present?
  end
end
