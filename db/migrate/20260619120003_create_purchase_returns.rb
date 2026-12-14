# frozen_string_literal: true

# Dedicated table for Purchase Returns, split out of `purchases` (where they
# lived as kind: PurchaseReturn / InwardReturn).  Mirrors `purchases`
# column-for-column so PurchaseReturn can reuse the VoucherHeader /
# VoucherPersistence concerns exactly like Purchase does.
class CreatePurchaseReturns < ActiveRecord::Migration[6.1]
  def change
    create_table :purchase_returns,
                 id: :integer,
                 charset: "utf8mb4",
                 collation: "utf8mb4_unicode_ci",
                 options: "ENGINE=InnoDB ROW_FORMAT=DYNAMIC" do |t|
      t.integer "sys_user_id"
      t.integer "kind"
      t.float "total_bill"
      t.float "amount"
      t.float "discount_price"
      t.integer "status"
      t.text "comment"
      t.datetime "created_at", null: false
      t.datetime "updated_at", null: false
      t.integer "voucher_id"
      t.integer "account_id"
      t.float "carriage", default: 0.0
      t.float "loading", default: 0.0
      t.bigint "order_id"
      t.bigint "staff_id"
      t.string "bill_no"
      t.string "user_name"
      t.string "destination"
      t.string "l_c"
      t.string "g_d"
      t.string "g_d_type"
      t.datetime "g_d_date"
      t.string "quantity"
      t.string "dispatched_to"
      t.datetime "despatch_date"
      t.string "job_no"
      t.string "reference_no"
      t.string "company_name"
      t.integer "with_gst"
      t.text "bank_detail"
      t.integer "payment_method"
      t.text "payment_detail"
      t.string "guid"
      t.text "qr_code"
      t.decimal "remaining_balance", precision: 10
      t.float "labour"
      t.text "external_comments"
      t.float "party_rent"
      t.integer "purchase_id"
      t.string "deposit_type"
      t.float "vat", default: 0.0
      t.float "vat_prct", default: 0.0
      t.datetime "start_date"
      t.datetime "end_date"
      t.string "makkah_hotel"
      t.string "madinah_hotel"

      t.datetime "deleted_at"
      t.bigint "legacy_psd_id"

      t.index ["account_id"], name: "index_purchase_returns_on_account_id"
      t.index ["deleted_at"], name: "index_purchase_returns_on_deleted_at"
      t.index ["kind"], name: "index_purchase_returns_on_kind"
      t.index ["legacy_psd_id"], name: "index_purchase_returns_on_legacy_psd_id"
      t.index ["order_id"], name: "index_purchase_returns_on_order_id"
      t.index ["purchase_id"], name: "index_purchase_returns_on_purchase_id"
      t.index ["staff_id"], name: "index_purchase_returns_on_staff_id"
      t.index ["sys_user_id"], name: "index_purchase_returns_on_sys_user_id"
    end
  end
end
