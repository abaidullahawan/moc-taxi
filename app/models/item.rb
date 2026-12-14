class Item < ApplicationRecord
  acts_as_paranoid
  belongs_to :item_type
  belongs_to :product_category, optional: true
  belongs_to :product_sub_category, optional: true
  belongs_to :product_group, optional: true

  has_many :chart_of_account_links, as: :chartable

  enum status: %i[Active Passive]
  enum purchase_type: %i[Local Import]

  enum quantity_type: %i[Piece Weight Feet Dumper Volume Inch Kilogram PCS]
  enum weight_type: %i[KG LTR Grams Sqr Dumpar Ton Unit]

  # Display labels (UI + purchase line badge). Kilogram stores as enum key because
  # weight_type already owns KG? on this model.
  QUANTITY_TYPE_LABELS = {
    'Piece' => 'Piece',
    'Weight' => 'Weight',
    'Feet' => 'FEET',
    'Dumper' => 'Dumper',
    'Volume' => 'Volume',
    'Inch' => 'INCH',
    'Kilogram' => 'KG',
    'PCS' => 'PCS'
  }.freeze

  def self.quantity_type_options_for_select
    quantity_types.keys.map { |key| [QUANTITY_TYPE_LABELS.fetch(key, key.humanize), key] }
  end

  # Product stores the same integers but has no enum (purchase_unit clashes with
  # Piece) — option values must be ints, not "Feet", or Rails casts "Feet" to 0.
  def self.quantity_type_options_for_product
    quantity_types.map { |key, int| [QUANTITY_TYPE_LABELS.fetch(key, key.humanize), int] }
  end

  def self.weight_type_options_for_product
    weight_types.map { |key, int| [key.humanize, int] }
  end

  def self.coerce_quantity_type(value)
    coerce_stored_enum(quantity_types, value)
  end

  def self.coerce_weight_type(value)
    coerce_stored_enum(weight_types, value)
  end

  def self.coerce_stored_enum(map, value)
    return nil if value.nil? || value == ''
    return value if value.is_a?(Integer)

    str = value.to_s
    return str.to_i if str.match?(/\A-?\d+\z/)

    map[str]
  end

  def quantity_type_label
    return if quantity_type.blank?

    QUANTITY_TYPE_LABELS.fetch(quantity_type, quantity_type.humanize)
  end

  has_paper_trail ignore: [:updated_at]
  include StockLoggable
  # Stock held per branch; items.stock stays the total.
  include BranchStocked

end
