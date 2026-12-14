# frozen_string_literal: true

# Line items for Purchase Returns.  Mirrors `purchase_items` so
# PurchaseReturnItem can reuse the same model behaviour, pointing at
# purchase_return_id instead of purchase_id.
class CreatePurchaseReturnItems < ActiveRecord::Migration[6.1]
  def change
    create_table :purchase_return_items,
                 id: :integer,
                 charset: "utf8mb4",
                 collation: "utf8mb4_unicode_ci",
                 options: "ENGINE=InnoDB ROW_FORMAT=DYNAMIC" do |t|
      t.bigint "purchase_return_id"
      t.integer "item_id"
      t.float "quantity"
      t.float "cost_price"
      t.float "sale_price"
      t.float "total_cost_price"
      t.float "total_sale_price"
      t.integer "status"
      t.text "comment"
      t.datetime "created_at", null: false
      t.datetime "updated_at", null: false
      t.integer "product_id"
      t.integer "kind"
      t.string "size_1", default: "0"
      t.string "size_2", default: "0"
      t.string "size_3", default: "0"
      t.string "size_4", default: "0"
      t.string "size_5", default: "0"
      t.string "size_6", default: "0"
      t.string "size_7", default: "0"
      t.string "size_8", default: "0"
      t.string "size_9", default: "0"
      t.string "size_10", default: "0"
      t.string "size_11", default: "0"
      t.string "size_12", default: "0"
      t.string "size_13", default: "0"
      t.float "discount_price", default: 0.0
      t.integer "purchase_sale_type", default: 0
      t.datetime "expiry_date"
      t.float "remaining_quantity"
      t.float "extra_expence"
      t.float "extra_quantity"
      t.decimal "gst", precision: 15, scale: 2
      t.decimal "gst_amount", precision: 15, scale: 2
      t.datetime "inward_date"
      t.datetime "closed_date"
      t.float "panelty_pandri"
      t.float "rent_pandri"
      t.float "total_pandri_bill"
      t.float "marla"
      t.float "square_feet"
      t.float "thakadar_mazdoori"

      t.bigint "legacy_psi_id"

      t.index ["item_id"], name: "index_purchase_return_items_on_item_id"
      t.index ["kind"], name: "index_purchase_return_items_on_kind"
      t.index ["legacy_psi_id"], name: "index_purchase_return_items_on_legacy_psi_id"
      t.index ["product_id"], name: "index_purchase_return_items_on_product_id"
      t.index ["purchase_return_id"], name: "index_purchase_return_items_on_purchase_return_id"
    end
  end
end
