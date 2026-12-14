# frozen_string_literal: true

module Restaurant
  # An order taken at a table (or a takeaway / delivery one with no table;
  # walk-in is no longer offered and is kept for the orders that have it). It
  # is open while the guests are ordering, then billed into a Sale
  # (Restaurant::BillOrder) or cancelled. Its lines keep the price they were
  # added at, so a later price change does not reach an open order.
  #
  # Numbered per day: daily_number restarts at 1 each business_date, and the
  # order is shown as "daily_number/id" as the legacy biller showed it. The
  # business_date is its opening's (the day the restaurant opened), so an order
  # after midnight before closing is still that day's, and its number follows on.
  class Order < ApplicationRecord
    enum order_type: { dine_in: 0, takeaway: 1, delivery: 2, walk_in: 3 }
    enum status: { open: 0, billed: 1, cancelled: 2 }
    enum service_charge_type: { fixed: 0, percent: 1 }, _prefix: :service_charge
    enum discount_type: { fixed: 0, percent: 1 }, _prefix: :discount
    # A delivery's payment: the rider collects cash at the door, or the
    # customer paid before it left. Declared as an attribute because a tenant
    # may not have the column yet (AddDeliveryPaymentToRestaurantOrders); it
    # is only written where it exists (delivery_payment_column?).
    DELIVERY_PAYMENTS = { 'cash_on_delivery' => 'Cash on delivery', 'advance' => 'Advance payment' }.freeze
    attribute :delivery_payment, :integer
    enum delivery_payment: { cash_on_delivery: 0, advance: 1 }, _prefix: :paid_by
    # What delivering it costs the customer, on top of the food: Restaurant
    # settings' delivery charge to begin with, changeable at the till. An
    # attribute for the same reason (AddDeliveryChargeToRestaurantOrders).
    attribute :delivery_charge, :decimal, default: 0

    belongs_to :table, optional: true, inverse_of: :orders
    belongs_to :customer, class_name: 'SysUser', foreign_key: :sys_user_id, optional: true
    belongs_to :waiter, class_name: 'Staff', foreign_key: :staff_id, optional: true
    belongs_to :sale, optional: true
    belongs_to :merged_into, class_name: 'Restaurant::Order', optional: true
    # The restaurant's opening it was taken in (Restaurant check-in); none on
    # orders from before openings were kept.
    belongs_to :opening, class_name: 'Restaurant::Opening', optional: true, inverse_of: :orders

    has_many :items, -> { order(:id) }, class_name: 'Restaurant::OrderItem', inverse_of: :order, dependent: :destroy
    has_many :kitchen_tickets, -> { order(:number) }, inverse_of: :order, dependent: :destroy

    validates :business_date, :daily_number, :opened_at, presence: true
    validates :table, presence: true, if: :dine_in?
    validates :table_id, uniqueness: { conditions: -> { open }, message: 'already has an open order' },
                         if: -> { open? && table_id? }
    validates :service_charge_value, :discount_value, numericality: { greater_than_or_equal_to: 0 }
    validates :service_charge_value, numericality: { less_than_or_equal_to: 100 }, if: :service_charge_percent?
    validates :discount_value, numericality: { less_than_or_equal_to: 100 }, if: :discount_percent?
    validates :delivery_charge, numericality: { greater_than_or_equal_to: 0 }, allow_nil: true

    has_paper_trail ignore: [:updated_at]

    before_save :settle_delivery_payment, :settle_delivery_charge

    scope :for_day, ->(date) { where(business_date: date) }

    # The next number for date. The unique (business_date, daily_number) index
    # settles two tills taking the same one; OpenOrder retries the loser.
    def self.next_daily_number(date)
      where(business_date: date).maximum(:daily_number).to_i + 1
    end

    # The delivery phone and address columns
    # (AddDeliveryDetailsToRestaurantOrders): migrations run per tenant
    # database, so a tenant may not have them yet.
    def self.delivery_details?
      column_names.include?('delivery_phone')
    end

    def self.delivery_payment_column?
      column_names.include?('delivery_payment')
    end

    def self.delivery_charge_column?
      column_names.include?('delivery_charge')
    end

    # "Cash on delivery" / "Advance payment"; nil off a delivery.
    def delivery_payment_label
      DELIVERY_PAYMENTS[delivery_payment] if delivery? && delivery_payment
    end

    # Cash the rider still has to bring back: an open delivery, not paid ahead.
    def collect_on_delivery?
      delivery? && open? && paid_by_cash_on_delivery?
    end

    def display_number
      "#{daily_number}/#{id}"
    end

    # The number staff call an order by on screen: today's, "#12".
    def short_number
      "##{daily_number}"
    end

    # The charges an order at table starts with: its area's service charge and
    # the table's own discount. OpenOrder, and the order screen before the
    # order is saved.
    def take_table_charges(table)
      area = table.dining_area
      self.service_charge_type = area.service_charge_type
      self.service_charge_value = area.service_charge_value
      self.discount_type = table.discount_type
      self.discount_value = table.discount_value
    end

    # Takeaway and delivery: served at the counter, with no table.
    def counter?
      table_id.nil?
    end

    def place_label
      table ? table.label : type_label
    end

    def type_label
      walk_in? ? 'Walk-in' : order_type.humanize
    end

    # ---- totals --------------------------------------------------------------

    def live_items
      items.reject(&:void?)
    end

    def subtotal
      live_items.sum(&:line_total).to_d
    end

    def service_charge_amount
      Restaurant.charge_for(service_charge_type, service_charge_value, subtotal)
    end

    # The delivery charge a delivery adds; nothing on any other order.
    def delivery_charge_amount
      delivery? ? delivery_charge.to_d : 0.to_d
    end

    # The discount is on the food and service, never the delivery charge.
    def discount_amount
      [Restaurant.charge_for(discount_type, discount_value, subtotal + service_charge_amount),
       subtotal + service_charge_amount].min
    end

    def total
      subtotal + service_charge_amount + delivery_charge_amount - discount_amount
    end

    def opened_by
      User.find_by(id: opened_by_id) if opened_by_id
    end

    private

    # A delivery is cash on delivery unless told otherwise; any other order
    # has no delivery payment (the till posts the choice whatever the type).
    def settle_delivery_payment
      if delivery?
        self.delivery_payment ||= 'cash_on_delivery'
      else
        self.delivery_payment = nil
      end
    end

    # A blank charge is none; only a delivery keeps one.
    def settle_delivery_charge
      self.delivery_charge = delivery? ? delivery_charge.to_d : 0
    end
  end
end
