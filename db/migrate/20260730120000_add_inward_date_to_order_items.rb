# frozen_string_literal: true

# Records which inward receipt an outward booking line was taken from, since
# several receipts can share a customer+product+marka+challan and there is no FK.
# Date, not datetime: every consumer compares this at date granularity.
class AddInwardDateToOrderItems < ActiveRecord::Migration[6.1]
  def change
    add_column :order_items, :inward_date, :date
  end
end
