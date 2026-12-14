# frozen_string_literal: true

# The restaurant / fast-food module: the floor (dining areas and their
# tables), the orders taken at them, the kitchen tickets (KOTs) that send their
# lines to the kitchen, and billing an order into a Sale.
#
#   models    Restaurant::DiningArea, Table, Order, OrderItem, KitchenTicket
#   services  app/services/restaurant/ (OpenOrder, AddItems, SendToKitchen,
#             TransferOrder, BillOrder, CancelOrder, VoidItem)
#   screens   app/controllers/restaurant/ (floor, orders, bills, kitchen, settings)
#
# It belongs to FastFood companies (sys_type), and is switched on per company
# by Settings (PosSetting extra_settings 'restaurant'). Its tables are tenant
# tables, prefixed restaurant_.
module Restaurant
  def self.table_name_prefix
    'restaurant_'
  end

  # An adjustment given as a fixed amount (kind fixed) or a percentage of base
  # (kind percent), rounded to the whole rupee (half up). Used for a service
  # charge and for a discount. Rounded to the paisa, 10% service on 1,235 came
  # to 123.50 and the bill to 1,358.50, which the cashier then rounded by hand;
  # menu prices are whole (Product#round_sale_for_restaurant), so whole charges
  # keep the bill whole. restaurant.js's charge() rounds the same way.
  def self.charge_for(kind, value, base)
    amount = kind.to_s == 'percent' ? base.to_d * value.to_d / 100 : value.to_d
    amount.round(0)
  end

  # Raised by a service for a request it refuses (an order that is not open, a
  # table already taken ...). The message is shown to the user as it is.
  class Error < StandardError; end
end
