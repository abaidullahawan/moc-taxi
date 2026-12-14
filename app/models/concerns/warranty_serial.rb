# frozen_string_literal: true

# A table of the warranty pages -- one row per serial that moved one way, each
# linked to its serial_numbers row (serial_number_id):
#
#   WarrantyIn   (warranties_in)   Warranties In: serials that came in --
#                purchases, sale returns and customer-side Damage /
#                Settlements
#   WarrantyOut  (warranties_out)  Warranties Out: serials that went out --
#                sales, purchase returns and supplier-side Damage /
#                Settlements
#
# The way a row moved is SerialNumber.movement_sql. serial_numbers stays the
# index of every serial on every voucher, both sides in one table. Each row
# here mirrors its serial_numbers row with what the page lists and filters on
# (serial, product, voucher, party, date, price); WarrantySerials writes both
# in step. A serial's standing is worked out on serial_numbers, where both
# sides are, and read here through the link: each page shows the standings of
# its own main kind -- bought serials on In, sold ones on Out (.side).
module WarrantySerial
  extend ActiveSupport::Concern

  # The table of a page: WarrantyIn for 'purchase', WarrantyOut for 'sale'.
  def self.model_for(side)
    side.to_s == 'sale' ? WarrantyOut : WarrantyIn
  end

  def self.models
    [WarrantyIn, WarrantyOut]
  end

  included do
    include VoucherLinked

    belongs_to :serial_number
    belongs_to :product
    belongs_to :product_warranty
    belongs_to :sys_user, optional: true
    belongs_to :settlement, optional: true
    belongs_to :serial_adjustment, optional: true

    scope :under_warranty, ->(now = Time.current) { where(warranty_period_sql('>='), now) }
    scope :warranty_expired, ->(now = Time.current) { where(warranty_period_sql('<'), now) }
    scope :without_warranty_period, -> { where.not(Arel.sql(warranty_period_sql)) }
  end

  class_methods do
    def statuses
      SerialNumber::STATUSES.fetch(side)
    end

    # The row's standing (SerialNumber.status_sql) on its linked serial_numbers
    # row, as SQL: NULL for any row but the page's main kind (a purchase on In,
    # a sale on Out) -- a return or a damage row has none, as there.
    def status_sql
      sn = SerialNumber.quoted_table_name
      "(SELECT #{SerialNumber.status_sql(side)} FROM #{sn} WHERE #{sn}.id = #{quoted_table_name}.serial_number_id)"
    end

    # Warranty runs from the voucher date for the product's warranty_months.
    # EXISTS rather than a join, so it never collides with the products join a
    # Ransack filter (product_item_type_id_eq) adds.
    def warranty_period_sql(compare = nil)
      t = quoted_table_name
      sql = "EXISTS (SELECT 1 FROM products wp WHERE wp.id = #{t}.product_id AND wp.warranty_months > 0"
      sql += " AND DATE_ADD(#{t}.voucher_date, INTERVAL wp.warranty_months MONTH) #{compare} ?" if compare
      "#{sql})"
    end
  end

  def side
    self.class.side
  end

  # Set by the list's select (status_sql AS warranty_status) when present.
  def status
    has_attribute?(:warranty_status) ? self[:warranty_status] : nil
  end

  def warranty_until
    months = product&.warranty_months.to_i
    return if months <= 0 || voucher_date.nil?

    voucher_date + months.months
  end
end
