# frozen_string_literal: true

# Umrah taxi route lines stash per-trip ops data on purchase_sale_items.size_*.
module TaxiRouteLineFields
  PAYMENT_TYPE_ATTR = :size_1
  DRIVER_NAME_ATTR = :size_2
  DRIVER_PHONE_ATTR = :size_3
  DRIVER_PAY_ATTR = :size_4
  DRIVER_STAFF_ID_ATTR = :size_5
  PAYMENT_STATUS_ATTR = :size_7

  PAYMENT_TYPES = %w[Cash Voucher].freeze
  PAYMENT_STATUSES = [
    'Cash Paid',
    'Cash Unpaid',
    'Voucher Paid',
    'Voucher Unpaid',
    'Cancel'
  ].freeze

  RANSACK_PAYMENT_TYPE = 'purchase_sale_items_size_1_eq'
  RANSACK_DRIVER_STAFF = 'taxi_driver_staff_id_eq'
  RANSACK_PAYMENT_STATUS = 'purchase_sale_items_size_7_eq'
end