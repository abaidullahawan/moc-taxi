class CreateOrderOutwards < ActiveRecord::Migration[6.1]
  def change
    create_table :order_outwards do |t|
      t.bigint :sys_user_id
      t.bigint :account_id
      t.integer :voucher_id
      t.float :total_bill
      t.float :amount
      t.float :discount_price
      t.integer :status
      t.text :comment
      t.text :external_comments
      t.float :carriage
      t.float :loading
      t.integer :with_gst
      t.integer :payment_method
      t.text :bank_detail
      t.string :guid
      t.bigint :legacy_id
      t.timestamps
    end

    add_index :order_outwards, :sys_user_id
    add_index :order_outwards, :account_id
    add_index :order_outwards, :legacy_id

    create_table :order_outward_items do |t|
      t.bigint :order_outward_id
      t.bigint :product_id
      t.bigint :item_id
      # Replaces the legacy abuse of order_items.comment, which held the
      # outward quantity as text (order_outwards#index summed it as a number).
      t.float :quantity
      t.string :marka
      t.string :builty_no
      t.string :vehicle_no
      t.string :challan_no
      t.float :cost_price
      t.float :sale_price
      t.float :total_cost_price
      t.float :total_sale_price
      t.integer :status
      t.text :comment
      t.bigint :legacy_id
      t.timestamps
    end

    add_index :order_outward_items, :order_outward_id
    add_index :order_outward_items, :product_id
    add_index :order_outward_items, :legacy_id
    add_index :order_outward_items, %i[product_id marka challan_no],
              name: 'index_order_outward_items_on_lot'
  end
end
