class CreateColdStorageOutwards < ActiveRecord::Migration[6.1]
  def change
    create_table :cold_storage_outwards do |t|
      t.bigint :sys_user_id
      t.bigint :account_id
      t.bigint :order_outward_id
      t.bigint :staff_id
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
      t.string :bill_no
      t.string :user_name
      t.string :destination
      t.string :l_c
      t.string :g_d
      t.string :g_d_type
      t.datetime :g_d_date
      t.string :dispatched_to
      t.datetime :despatch_date
      t.string :job_no
      t.string :reference_no
      t.string :company_name
      t.float :party_rent
      t.float :labour
      t.decimal :remaining_balance, precision: 15, scale: 2
      t.bigint :legacy_id
      t.timestamps
    end

    add_index :cold_storage_outwards, :sys_user_id
    add_index :cold_storage_outwards, :account_id
    add_index :cold_storage_outwards, :order_outward_id
    add_index :cold_storage_outwards, :staff_id
    add_index :cold_storage_outwards, :legacy_id

    create_table :cold_storage_outward_items do |t|
      t.bigint :cold_storage_outward_id
      t.bigint :product_id
      t.bigint :item_id

      # Named replacements for the generic size_N columns. Note size_4 meant
      # billing_months on an inward row but total_qty on an outward row -- the
      # split into two tables is what lets both have an honest name.
      t.string :marka
      t.string :challan_no
      t.decimal :stock_qty, precision: 15, scale: 2
      t.string :room_no
      t.string :rack_no
      t.decimal :remaining_qty, precision: 15, scale: 2
      t.integer :billing_days
      t.decimal :total_qty, precision: 15, scale: 2

      t.float :quantity
      t.float :cost_price
      t.float :sale_price
      t.float :total_cost_price
      t.float :total_sale_price
      t.datetime :inward_date
      t.datetime :closed_date
      t.float :rent_pandri
      t.float :panelty_pandri
      t.float :total_pandri_bill
      t.float :thakadar_mazdoori
      t.float :balance_qty
      t.decimal :gst, precision: 15, scale: 2
      t.decimal :gst_amount, precision: 15, scale: 2
      t.float :discount_price
      t.integer :status
      t.text :comment
      t.bigint :legacy_id
      t.timestamps
    end

    add_index :cold_storage_outward_items, :cold_storage_outward_id,
              name: 'index_cs_outward_items_on_cs_outward_id'
    add_index :cold_storage_outward_items, :product_id,
              name: 'index_cs_outward_items_on_product_id'
    add_index :cold_storage_outward_items, :legacy_id,
              name: 'index_cs_outward_items_on_legacy_id'
    add_index :cold_storage_outward_items, %i[product_id marka challan_no],
              name: 'index_cs_outward_items_on_lot'
    # outwards_for_inward() filters by DATE(inward_date) within a lot.
    add_index :cold_storage_outward_items, :inward_date,
              name: 'index_cs_outward_items_on_inward_date'
  end
end
