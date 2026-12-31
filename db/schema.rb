# This file is auto-generated from the current state of the database. Instead
# of editing this file, please use the migrations feature of Active Record to
# incrementally modify your database, and then regenerate this schema definition.
#
# This file is the source Rails uses to define your schema when running `bin/rails
# db:schema:load`. When creating a new database, `bin/rails db:schema:load` tends to
# be faster and is potentially less error prone than running all of your
# migrations from scratch. Old migrations may fail to apply correctly if those
# migrations use external dependencies or application code.
#
# It's strongly recommended that you check this file into your version control system.

ActiveRecord::Schema[7.1].define(version: 202511291154151111) do
  create_table "account_types", charset: "utf8mb4", collation: "utf8mb4_unicode_ci", force: :cascade do |t|
    t.string "title"
    t.json "extra_settings"
    t.text "comment"
    t.string "code"
    t.datetime "deleted_at", precision: nil
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
  end

  create_table "accounts", id: :integer, charset: "utf8mb4", collation: "utf8mb4_unicode_ci", options: "ENGINE=InnoDB ROW_FORMAT=DYNAMIC", force: :cascade do |t|
    t.string "title"
    t.string "bank_name"
    t.string "iban_number"
    t.decimal "amount", precision: 15, scale: 5
    t.datetime "created_at", precision: nil, null: false
    t.datetime "updated_at", precision: nil, null: false
    t.text "comment"
    t.bigint "user_id"
    t.boolean "default_account", default: false
    t.bigint "chart_of_account_id"
    t.string "new_column_name"
    t.string "code"
    t.datetime "deleted_at", precision: nil
    t.bigint "account_type_id_id"
    t.bigint "account_type_id"
    t.index ["account_type_id"], name: "index_accounts_on_account_type_id"
    t.index ["account_type_id_id"], name: "index_accounts_on_account_type_id_id"
    t.index ["chart_of_account_id"], name: "index_accounts_on_chart_of_account_id"
    t.index ["deleted_at"], name: "index_accounts_on_deleted_at"
    t.index ["user_id"], name: "index_accounts_on_user_id"
  end

  create_table "active_storage_attachments", id: :integer, charset: "utf8mb4", collation: "utf8mb4_unicode_ci", options: "ENGINE=InnoDB ROW_FORMAT=DYNAMIC", force: :cascade do |t|
    t.string "name", null: false
    t.string "record_type", null: false
    t.integer "record_id", null: false
    t.integer "blob_id", null: false
    t.datetime "created_at", precision: nil, null: false
    t.index ["blob_id"], name: "index_active_storage_attachments_on_blob_id"
    t.index ["record_type", "record_id", "name", "blob_id"], name: "index_active_storage_attachments_uniqueness", unique: true
  end

  create_table "active_storage_blobs", id: :integer, charset: "utf8mb4", collation: "utf8mb4_unicode_ci", options: "ENGINE=InnoDB ROW_FORMAT=DYNAMIC", force: :cascade do |t|
    t.string "key", null: false
    t.string "filename", null: false
    t.string "content_type"
    t.text "metadata"
    t.bigint "byte_size", null: false
    t.string "checksum", null: false
    t.datetime "created_at", precision: nil, null: false
    t.string "service_name", null: false
    t.index ["key"], name: "index_active_storage_blobs_on_key", unique: true
  end

  create_table "active_storage_variant_records", charset: "utf8mb4", collation: "utf8mb4_unicode_ci", options: "ENGINE=InnoDB ROW_FORMAT=DYNAMIC", force: :cascade do |t|
    t.bigint "blob_id", null: false
    t.string "variation_digest", null: false
    t.index ["blob_id", "variation_digest"], name: "index_active_storage_variant_records_uniqueness", unique: true
  end

  create_table "activities", charset: "utf8mb4", collation: "utf8mb4_unicode_ci", options: "ENGINE=InnoDB ROW_FORMAT=DYNAMIC", force: :cascade do |t|
    t.string "trackable_type"
    t.bigint "trackable_id"
    t.string "owner_type"
    t.bigint "owner_id"
    t.string "key"
    t.text "parameters"
    t.string "recipient_type"
    t.bigint "recipient_id"
    t.datetime "created_at", precision: nil, null: false
    t.datetime "updated_at", precision: nil, null: false
    t.index ["owner_id", "owner_type"], name: "index_activities_on_owner_id_and_owner_type"
    t.index ["owner_type", "owner_id"], name: "index_activities_on_owner"
    t.index ["recipient_id", "recipient_type"], name: "index_activities_on_recipient_id_and_recipient_type"
    t.index ["recipient_type", "recipient_id"], name: "index_activities_on_recipient"
    t.index ["trackable_id", "trackable_type"], name: "index_activities_on_trackable_id_and_trackable_type"
    t.index ["trackable_type", "trackable_id"], name: "index_activities_on_trackable"
  end

  create_table "api_tokens", charset: "utf8mb4", collation: "utf8mb4_unicode_ci", force: :cascade do |t|
    t.string "kind", limit: 16, null: false
    t.string "company", null: false
    t.integer "user_id"
    t.bigint "parent_id"
    t.string "name"
    t.string "token_digest", limit: 64, null: false
    t.datetime "expires_at", null: false
    t.datetime "last_used_at"
    t.datetime "revoked_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["kind", "company"], name: "index_api_tokens_on_kind_and_company"
    t.index ["parent_id"], name: "index_api_tokens_on_parent_id"
    t.index ["token_digest"], name: "index_api_tokens_on_token_digest", unique: true
    t.index ["user_id"], name: "index_api_tokens_on_user_id"
  end

  create_table "attendances", charset: "utf8mb4", collation: "utf8mb4_unicode_ci", force: :cascade do |t|
    t.datetime "date", precision: nil
    t.text "comment"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.string "new_column_name"
    t.string "code"
  end

  create_table "branch_stocks", charset: "utf8mb4", collation: "utf8mb4_unicode_ci", force: :cascade do |t|
    t.bigint "branch_id", null: false
    t.string "stockable_type", null: false
    t.bigint "stockable_id", null: false
    t.float "quantity", default: 0.0, null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["branch_id", "stockable_type", "stockable_id"], name: "index_branch_stocks_on_branch_and_stockable", unique: true
    t.index ["stockable_type", "stockable_id"], name: "index_branch_stocks_on_stockable_type_and_stockable_id"
  end

  create_table "branch_users", charset: "utf8mb4", collation: "utf8mb4_unicode_ci", force: :cascade do |t|
    t.bigint "branch_id", null: false
    t.bigint "user_id", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["branch_id", "user_id"], name: "index_branch_users_on_branch_id_and_user_id", unique: true
    t.index ["user_id"], name: "index_branch_users_on_user_id"
  end

  create_table "branches", charset: "utf8mb4", collation: "utf8mb4_unicode_ci", force: :cascade do |t|
    t.string "title", null: false
    t.string "code"
    t.string "address"
    t.string "phone"
    t.text "comment"
    t.boolean "active", default: true, null: false
    t.integer "position"
    t.bigint "created_by_id"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.datetime "deleted_at"
    t.index ["deleted_at"], name: "index_branches_on_deleted_at"
  end

  create_table "call_logs", charset: "utf8mb4", collation: "utf8mb4_unicode_ci", force: :cascade do |t|
    t.string "caller_name"
    t.string "phone_number"
    t.integer "call_type", default: 0
    t.integer "duration"
    t.text "notes"
    t.datetime "called_at", precision: nil
    t.integer "user_id"
    t.integer "sys_user_id"
    t.datetime "deleted_at", precision: nil
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.integer "lead_id"
    t.string "own_number", limit: 30
    t.string "channel", limit: 20
    t.string "external_id", limit: 128
    t.index ["called_at"], name: "index_call_logs_on_called_at"
    t.index ["deleted_at"], name: "index_call_logs_on_deleted_at"
    t.index ["external_id"], name: "index_call_logs_on_external_id", unique: true
    t.index ["lead_id"], name: "index_call_logs_on_lead_id"
    t.index ["own_number"], name: "index_call_logs_on_own_number"
    t.index ["phone_number"], name: "index_call_logs_on_phone_number"
    t.index ["sys_user_id"], name: "index_call_logs_on_sys_user_id"
    t.index ["user_id"], name: "index_call_logs_on_user_id"
  end

  create_table "chart_of_account_links", charset: "utf8mb4", collation: "utf8mb4_unicode_ci", force: :cascade do |t|
    t.string "chartable_type"
    t.bigint "chartable_id"
    t.bigint "chart_of_account_id"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.string "new_column_name"
    t.string "code"
    t.index ["chart_of_account_id"], name: "index_chart_of_account_links_on_chart_of_account_id"
    t.index ["chartable_type", "chartable_id"], name: "index_chart_of_account_links_on_chartable"
  end

  create_table "chart_of_accounts", charset: "utf8mb4", collation: "utf8mb4_unicode_ci", force: :cascade do |t|
    t.text "title"
    t.integer "parent_id"
    t.float "balance"
    t.string "status"
    t.string "code"
    t.string "nature"
    t.string "area"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
  end

  create_table "cities", id: :integer, charset: "utf8mb4", collation: "utf8mb4_unicode_ci", options: "ENGINE=InnoDB ROW_FORMAT=DYNAMIC", force: :cascade do |t|
    t.string "title"
    t.text "comment"
    t.datetime "created_at", precision: nil, null: false
    t.datetime "updated_at", precision: nil, null: false
    t.string "code"
    t.string "new_column_name"
    t.datetime "deleted_at", precision: nil
    t.index ["deleted_at"], name: "index_cities_on_deleted_at"
  end

  create_table "client_statuses", charset: "utf8mb4", collation: "utf8mb4_unicode_ci", force: :cascade do |t|
    t.string "title"
    t.string "code"
    t.text "comment"
    t.datetime "deleted_at", precision: nil
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["deleted_at"], name: "index_client_statuses_on_deleted_at"
  end

  create_table "cold_storage_inward_items", charset: "utf8mb4", collation: "utf8mb4_unicode_ci", force: :cascade do |t|
    t.bigint "cold_storage_inward_id"
    t.bigint "product_id"
    t.bigint "item_id"
    t.string "marka"
    t.string "builty_no"
    t.string "vehicle_no"
    t.string "challan_no"
    t.decimal "stock_qty", precision: 15, scale: 2
    t.string "room_no"
    t.string "rack_no"
    t.integer "billing_days"
    t.integer "billing_months"
    t.decimal "total_mazdoori", precision: 15, scale: 2
    t.float "quantity"
    t.float "cost_price"
    t.float "sale_price"
    t.float "total_cost_price"
    t.float "total_sale_price"
    t.datetime "inward_date", precision: nil
    t.datetime "closed_date", precision: nil
    t.float "rent_pandri"
    t.float "panelty_pandri"
    t.float "total_pandri_bill"
    t.float "thakadar_mazdoori"
    t.float "balance_qty"
    t.decimal "gst", precision: 15, scale: 2
    t.decimal "gst_amount", precision: 15, scale: 2
    t.float "discount_price"
    t.integer "status"
    t.text "comment"
    t.bigint "legacy_id"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["cold_storage_inward_id"], name: "index_cs_inward_items_on_cs_inward_id"
    t.index ["legacy_id"], name: "index_cs_inward_items_on_legacy_id"
    t.index ["product_id", "marka", "challan_no"], name: "index_cs_inward_items_on_lot"
    t.index ["product_id"], name: "index_cs_inward_items_on_product_id"
  end

  create_table "cold_storage_inwards", charset: "utf8mb4", collation: "utf8mb4_unicode_ci", force: :cascade do |t|
    t.bigint "sys_user_id"
    t.bigint "account_id"
    t.bigint "order_inward_id"
    t.bigint "staff_id"
    t.integer "voucher_id"
    t.float "total_bill"
    t.float "amount"
    t.float "discount_price"
    t.integer "status"
    t.text "comment"
    t.text "external_comments"
    t.float "carriage"
    t.float "loading"
    t.integer "with_gst"
    t.integer "payment_method"
    t.text "bank_detail"
    t.string "guid"
    t.string "bill_no"
    t.string "user_name"
    t.string "destination"
    t.string "l_c"
    t.string "g_d"
    t.string "g_d_type"
    t.datetime "g_d_date", precision: nil
    t.string "dispatched_to"
    t.datetime "despatch_date", precision: nil
    t.string "job_no"
    t.string "reference_no"
    t.string "company_name"
    t.float "party_rent"
    t.float "labour"
    t.decimal "remaining_balance", precision: 15, scale: 2
    t.bigint "legacy_id"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.datetime "deleted_at", precision: nil
    t.index ["account_id"], name: "index_cold_storage_inwards_on_account_id"
    t.index ["deleted_at"], name: "index_cold_storage_inwards_on_deleted_at"
    t.index ["legacy_id"], name: "index_cold_storage_inwards_on_legacy_id"
    t.index ["order_inward_id"], name: "index_cold_storage_inwards_on_order_inward_id"
    t.index ["staff_id"], name: "index_cold_storage_inwards_on_staff_id"
    t.index ["sys_user_id"], name: "index_cold_storage_inwards_on_sys_user_id"
  end

  create_table "cold_storage_outward_items", charset: "utf8mb4", collation: "utf8mb4_unicode_ci", force: :cascade do |t|
    t.bigint "cold_storage_outward_id"
    t.bigint "product_id"
    t.bigint "item_id"
    t.string "marka"
    t.string "challan_no"
    t.decimal "stock_qty", precision: 15, scale: 2
    t.string "room_no"
    t.string "rack_no"
    t.decimal "remaining_qty", precision: 15, scale: 2
    t.integer "billing_days"
    t.decimal "total_qty", precision: 15, scale: 2
    t.float "quantity"
    t.float "cost_price"
    t.float "sale_price"
    t.float "total_cost_price"
    t.float "total_sale_price"
    t.datetime "inward_date", precision: nil
    t.datetime "closed_date", precision: nil
    t.float "rent_pandri"
    t.float "panelty_pandri"
    t.float "total_pandri_bill"
    t.float "thakadar_mazdoori"
    t.float "balance_qty"
    t.decimal "gst", precision: 15, scale: 2
    t.decimal "gst_amount", precision: 15, scale: 2
    t.float "discount_price"
    t.integer "status"
    t.text "comment"
    t.bigint "legacy_id"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["cold_storage_outward_id"], name: "index_cs_outward_items_on_cs_outward_id"
    t.index ["inward_date"], name: "index_cs_outward_items_on_inward_date"
    t.index ["legacy_id"], name: "index_cs_outward_items_on_legacy_id"
    t.index ["product_id", "marka", "challan_no"], name: "index_cs_outward_items_on_lot"
    t.index ["product_id"], name: "index_cs_outward_items_on_product_id"
  end

  create_table "cold_storage_outwards", charset: "utf8mb4", collation: "utf8mb4_unicode_ci", force: :cascade do |t|
    t.bigint "sys_user_id"
    t.bigint "account_id"
    t.bigint "order_outward_id"
    t.bigint "staff_id"
    t.integer "voucher_id"
    t.float "total_bill"
    t.float "amount"
    t.float "discount_price"
    t.integer "status"
    t.text "comment"
    t.text "external_comments"
    t.float "carriage"
    t.float "loading"
    t.integer "with_gst"
    t.integer "payment_method"
    t.text "bank_detail"
    t.string "guid"
    t.string "bill_no"
    t.string "user_name"
    t.string "destination"
    t.string "l_c"
    t.string "g_d"
    t.string "g_d_type"
    t.datetime "g_d_date", precision: nil
    t.string "dispatched_to"
    t.datetime "despatch_date", precision: nil
    t.string "job_no"
    t.string "reference_no"
    t.string "company_name"
    t.float "party_rent"
    t.float "labour"
    t.decimal "remaining_balance", precision: 15, scale: 2
    t.bigint "legacy_id"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.datetime "deleted_at", precision: nil
    t.index ["account_id"], name: "index_cold_storage_outwards_on_account_id"
    t.index ["deleted_at"], name: "index_cold_storage_outwards_on_deleted_at"
    t.index ["legacy_id"], name: "index_cold_storage_outwards_on_legacy_id"
    t.index ["order_outward_id"], name: "index_cold_storage_outwards_on_order_outward_id"
    t.index ["staff_id"], name: "index_cold_storage_outwards_on_staff_id"
    t.index ["sys_user_id"], name: "index_cold_storage_outwards_on_sys_user_id"
  end

  create_table "cold_storage_rack_stocks", charset: "utf8mb4", collation: "utf8mb4_unicode_ci", force: :cascade do |t|
    t.string "room_no"
    t.string "rack_no"
    t.decimal "quantity", precision: 15, scale: 2, null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.string "receipt_type"
    t.bigint "receipt_id"
    t.index ["receipt_type", "receipt_id"], name: "index_cs_rack_stocks_on_receipt"
    t.index ["room_no", "rack_no"], name: "index_cs_rack_stocks_on_location"
  end

  create_table "cold_storage_rack_transfer_items", charset: "utf8mb4", collation: "utf8mb4_unicode_ci", force: :cascade do |t|
    t.bigint "cold_storage_rack_transfer_id"
    t.bigint "sys_user_id"
    t.bigint "product_id"
    t.string "marka"
    t.string "challan_no"
    t.string "from_room_no"
    t.string "from_rack_no"
    t.string "to_room_no"
    t.string "to_rack_no"
    t.decimal "quantity", precision: 15, scale: 2
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.string "receipt_type"
    t.bigint "receipt_id"
    t.index ["cold_storage_rack_transfer_id"], name: "index_cs_rack_transfer_items_on_transfer_id"
    t.index ["from_room_no", "from_rack_no"], name: "index_cs_rack_transfer_items_on_from"
    t.index ["receipt_type", "receipt_id"], name: "index_cs_rack_transfer_items_on_receipt"
    t.index ["sys_user_id"], name: "index_cs_rack_transfer_items_on_sys_user_id"
    t.index ["to_room_no", "to_rack_no"], name: "index_cs_rack_transfer_items_on_to"
  end

  create_table "cold_storage_rack_transfers", charset: "utf8mb4", collation: "utf8mb4_unicode_ci", force: :cascade do |t|
    t.integer "voucher_id"
    t.string "guid"
    t.bigint "staff_id"
    t.decimal "labour", precision: 15, scale: 2
    t.text "comment"
    t.bigint "user_id"
    t.string "user_name"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.datetime "deleted_at", precision: nil
    t.index ["deleted_at"], name: "index_cold_storage_rack_transfers_on_deleted_at"
    t.index ["staff_id"], name: "index_cold_storage_rack_transfers_on_staff_id"
  end

  create_table "compaign_entries", charset: "utf8mb4", collation: "utf8mb4_unicode_ci", options: "ENGINE=InnoDB ROW_FORMAT=DYNAMIC", force: :cascade do |t|
    t.string "name"
    t.string "phone"
    t.string "mobile"
    t.string "email"
    t.text "comment"
    t.bigint "compaign_id"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.string "new_column_name"
    t.string "code"
    t.index ["compaign_id"], name: "index_compaign_entries_on_compaign_id"
  end

  create_table "compaigns", charset: "utf8mb4", collation: "utf8mb4_unicode_ci", options: "ENGINE=InnoDB ROW_FORMAT=DYNAMIC", force: :cascade do |t|
    t.string "title"
    t.text "comment"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.string "new_column_name"
    t.string "code"
  end

  create_table "complaint_responses", charset: "utf8mb4", collation: "utf8mb4_unicode_ci", force: :cascade do |t|
    t.integer "complaint_id", null: false
    t.integer "user_id", null: false
    t.text "body", null: false
    t.datetime "deleted_at", precision: nil
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["complaint_id"], name: "index_complaint_responses_on_complaint_id"
    t.index ["created_at"], name: "index_complaint_responses_on_created_at"
    t.index ["deleted_at"], name: "index_complaint_responses_on_deleted_at"
    t.index ["user_id"], name: "index_complaint_responses_on_user_id"
  end

  create_table "complaints", charset: "utf8mb4", collation: "utf8mb4_unicode_ci", force: :cascade do |t|
    t.string "title", null: false
    t.text "description", null: false
    t.string "priority", default: "medium", null: false
    t.string "category", default: "other", null: false
    t.string "status", default: "open", null: false
    t.integer "user_id", null: false
    t.text "developer_response"
    t.integer "responded_by_id"
    t.datetime "responded_at", precision: nil
    t.datetime "deleted_at", precision: nil
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.string "company_type"
    t.index ["category"], name: "index_complaints_on_category"
    t.index ["company_type"], name: "index_complaints_on_company_type"
    t.index ["deleted_at"], name: "index_complaints_on_deleted_at"
    t.index ["priority"], name: "index_complaints_on_priority"
    t.index ["responded_by_id"], name: "index_complaints_on_responded_by_id"
    t.index ["status"], name: "index_complaints_on_status"
    t.index ["user_id"], name: "index_complaints_on_user_id"
  end

  create_table "contacts", id: :integer, charset: "utf8mb4", collation: "utf8mb4_unicode_ci", options: "ENGINE=InnoDB ROW_FORMAT=DYNAMIC", force: :cascade do |t|
    t.string "address"
    t.string "home"
    t.string "office"
    t.string "mobile"
    t.string "fax"
    t.string "email"
    t.text "comment"
    t.integer "status"
    t.integer "country_id"
    t.integer "city_id"
    t.integer "sys_user_id"
    t.datetime "created_at", precision: nil, null: false
    t.datetime "updated_at", precision: nil, null: false
    t.text "permanent_address"
    t.integer "contactable_id"
    t.string "contactable_type"
    t.date "date_of_birth"
    t.string "new_column_name"
    t.string "code"
    t.index ["city_id"], name: "index_contacts_on_city_id"
    t.index ["country_id"], name: "index_contacts_on_country_id"
    t.index ["sys_user_id"], name: "index_contacts_on_sys_user_id"
  end

  create_table "contract_types", charset: "utf8mb4", collation: "utf8mb4_unicode_ci", force: :cascade do |t|
    t.string "code", null: false
    t.string "name", null: false
    t.text "description"
    t.integer "position", default: 0
    t.datetime "deleted_at", precision: nil
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["code"], name: "index_contract_types_on_code", unique: true
    t.index ["deleted_at"], name: "index_contract_types_on_deleted_at"
  end

  create_table "contract_versions", charset: "utf8mb4", collation: "utf8mb4_unicode_ci", force: :cascade do |t|
    t.bigint "contract_id", null: false
    t.integer "position", default: 1, null: false
    t.text "notes"
    t.integer "created_by_id"
    t.datetime "deleted_at", precision: nil
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["contract_id"], name: "index_contract_versions_on_contract_id"
    t.index ["deleted_at"], name: "index_contract_versions_on_deleted_at"
  end

  create_table "contracts", charset: "utf8mb4", collation: "utf8mb4_unicode_ci", force: :cascade do |t|
    t.bigint "contract_type_id", null: false
    t.string "contractable_type", null: false
    t.bigint "contractable_id", null: false
    t.string "party_b_type", null: false
    t.bigint "party_b_id", null: false
    t.string "title"
    t.string "reference_code"
    t.integer "status", default: 0, null: false
    t.date "effective_on"
    t.date "expires_on"
    t.text "notes"
    t.integer "created_by_id"
    t.datetime "deleted_at", precision: nil
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["contract_type_id"], name: "index_contracts_on_contract_type_id"
    t.index ["contractable_type", "contractable_id"], name: "index_contracts_on_contractable"
    t.index ["deleted_at"], name: "index_contracts_on_deleted_at"
    t.index ["expires_on"], name: "index_contracts_on_expires_on"
    t.index ["party_b_type", "party_b_id"], name: "index_contracts_on_party_b"
    t.index ["reference_code"], name: "index_contracts_on_reference_code"
    t.index ["status"], name: "index_contracts_on_status"
  end

  create_table "countries", id: :integer, charset: "utf8mb4", collation: "utf8mb4_unicode_ci", options: "ENGINE=InnoDB ROW_FORMAT=DYNAMIC", force: :cascade do |t|
    t.string "title"
    t.text "comment"
    t.datetime "created_at", precision: nil, null: false
    t.datetime "updated_at", precision: nil, null: false
    t.string "code"
    t.datetime "deleted_at", precision: nil
    t.index ["deleted_at"], name: "index_countries_on_deleted_at"
  end

  create_table "crm_targets", charset: "utf8mb4", collation: "utf8mb4_unicode_ci", force: :cascade do |t|
    t.string "kpi", null: false
    t.date "month", null: false
    t.integer "user_id"
    t.decimal "value", precision: 12, scale: 2, default: "0.0", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["month", "kpi", "user_id"], name: "index_crm_targets_on_month_kpi_user"
    t.index ["user_id"], name: "index_crm_targets_on_user_id"
  end

  create_table "crm_time_logs", charset: "utf8mb4", collation: "utf8mb4_unicode_ci", force: :cascade do |t|
    t.integer "user_id", null: false
    t.date "date", null: false
    t.integer "seconds", default: 0, null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["date"], name: "index_crm_time_logs_on_date"
    t.index ["user_id", "date"], name: "index_crm_time_logs_on_user_id_and_date", unique: true
  end

  create_table "crontests", charset: "utf8mb4", collation: "utf8mb4_unicode_ci", options: "ENGINE=InnoDB ROW_FORMAT=DYNAMIC", force: :cascade do |t|
    t.string "name"
    t.datetime "created_at", precision: nil, null: false
    t.datetime "updated_at", precision: nil, null: false
    t.string "new_column_name"
    t.string "code"
  end

  create_table "csv_templates", charset: "utf8mb4", collation: "utf8mb4_unicode_ci", force: :cascade do |t|
    t.string "title"
    t.string "table_name"
    t.json "header"
    t.text "comment"
    t.string "method_name"
    t.text "instruction"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.json "extra_settings"
    t.json "default_content"
    t.string "new_column_name"
    t.string "code"
    t.datetime "deleted_at", precision: nil
    t.index ["deleted_at"], name: "index_csv_templates_on_deleted_at"
  end

  create_table "daily_attendances", charset: "utf8mb4", collation: "utf8mb4_unicode_ci", force: :cascade do |t|
    t.datetime "check_in", precision: nil
    t.datetime "check_out", precision: nil
    t.string "total_time"
    t.text "comment"
    t.bigint "staff_id"
    t.bigint "attendance_id"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.string "new_column_name"
    t.string "code"
    t.index ["attendance_id"], name: "index_daily_attendances_on_attendance_id"
    t.index ["staff_id"], name: "index_daily_attendances_on_staff_id"
  end

  create_table "daily_books", charset: "utf8mb4", collation: "utf8mb4_unicode_ci", options: "ENGINE=InnoDB ROW_FORMAT=DYNAMIC", force: :cascade do |t|
    t.datetime "book_date", precision: nil
    t.float "total_paid"
    t.float "total_remaining"
    t.bigint "department_id"
    t.text "comment"
    t.datetime "created_at", precision: nil, null: false
    t.datetime "updated_at", precision: nil, null: false
    t.float "wage_rate", default: 0.0
    t.float "quantity", default: 0.0
    t.float "amount", default: 0.0
    t.integer "status"
    t.integer "extra", default: 0
    t.float "coverge_rate", default: 0.0
    t.float "wage_debit", default: 0.0
    t.integer "brick_rohra", default: 0
    t.integer "tile_rohra", default: 0
    t.index ["department_id"], name: "index_daily_books_on_department_id"
  end

  create_table "daily_production_materials", charset: "utf8mb4", collation: "utf8mb4_unicode_ci", force: :cascade do |t|
    t.bigint "daily_production_id"
    t.integer "material_id"
    t.integer "item_id"
    t.integer "product_id"
    t.decimal "unit_quantity", precision: 15, scale: 4
    t.decimal "estimated_quantity", precision: 15, scale: 3
    t.decimal "actual_quantity", precision: 15, scale: 3
    t.decimal "cost_price", precision: 15, scale: 4
    t.decimal "estimated_cost", precision: 15, scale: 2
    t.decimal "actual_cost", precision: 15, scale: 2
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["daily_production_id"], name: "index_daily_production_materials_on_daily_production_id"
    t.index ["item_id"], name: "index_daily_production_materials_on_item_id"
    t.index ["material_id"], name: "index_daily_production_materials_on_material_id"
    t.index ["product_id"], name: "index_daily_production_materials_on_product_id"
  end

  create_table "daily_productions", charset: "utf8mb4", collation: "utf8mb4_unicode_ci", force: :cascade do |t|
    t.integer "production_id"
    t.integer "product_id"
    t.date "date"
    t.decimal "quantity", precision: 15, scale: 3
    t.decimal "unit_operation_cost", precision: 15, scale: 4
    t.decimal "operation_cost", precision: 15, scale: 2
    t.decimal "estimated_cost", precision: 15, scale: 2
    t.decimal "actual_cost", precision: 15, scale: 2
    t.decimal "total_cost", precision: 15, scale: 2
    t.text "comment"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.bigint "settlement_id"
    t.bigint "branch_id"
    t.index ["branch_id"], name: "index_daily_productions_on_branch_id"
    t.index ["date"], name: "index_daily_productions_on_date"
    t.index ["product_id"], name: "index_daily_productions_on_product_id"
    t.index ["production_id"], name: "index_daily_productions_on_production_id"
    t.index ["settlement_id"], name: "index_daily_productions_on_settlement_id"
  end

  create_table "daily_sales", id: :integer, charset: "utf8mb4", collation: "utf8mb4_unicode_ci", options: "ENGINE=InnoDB ROW_FORMAT=DYNAMIC", force: :cascade do |t|
    t.decimal "sale", precision: 10
    t.decimal "cash_out", precision: 10
    t.integer "shift"
    t.text "comment"
    t.datetime "created_at", precision: nil, null: false
    t.datetime "updated_at", precision: nil, null: false
    t.string "new_column_name"
    t.string "code"
  end

  create_table "db_backup_files", charset: "utf8mb4", collation: "utf8mb4_unicode_ci", force: :cascade do |t|
    t.string "company_type"
    t.string "folder_date"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.string "new_column_name"
    t.string "code"
  end

  create_table "deal_types", charset: "utf8mb4", collation: "utf8mb4_unicode_ci", force: :cascade do |t|
    t.string "title"
    t.string "code"
    t.text "comment"
    t.datetime "deleted_at", precision: nil
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["deleted_at"], name: "index_deal_types_on_deleted_at"
  end

  create_table "deals", charset: "utf8mb4", collation: "utf8mb4_unicode_ci", force: :cascade do |t|
    t.text "deal_detail"
    t.integer "comission"
    t.integer "file_share"
    t.integer "share"
    t.integer "agent_earning"
    t.bigint "staff_id"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.string "new_column_name"
    t.string "code"
    t.index ["staff_id"], name: "index_deals_on_staff_id"
  end

  create_table "departments", id: :integer, charset: "utf8mb4", collation: "utf8mb4_unicode_ci", options: "ENGINE=InnoDB ROW_FORMAT=DYNAMIC", force: :cascade do |t|
    t.string "code"
    t.string "title"
    t.text "comment"
    t.integer "status"
    t.datetime "created_at", precision: nil, null: false
    t.datetime "updated_at", precision: nil, null: false
    t.boolean "active", default: false
    t.datetime "deleted_at", precision: nil
    t.index ["deleted_at"], name: "index_departments_on_deleted_at"
  end

  create_table "expense_entries", id: :integer, charset: "utf8mb4", collation: "utf8mb4_unicode_ci", options: "ENGINE=InnoDB ROW_FORMAT=DYNAMIC", force: :cascade do |t|
    t.decimal "amount", precision: 10
    t.integer "expense_id"
    t.integer "expense_type_id"
    t.integer "account_id"
    t.text "comment"
    t.integer "status"
    t.datetime "created_at", precision: nil, null: false
    t.datetime "updated_at", precision: nil, null: false
    t.string "expenseable_type"
    t.bigint "expenseable_id"
    t.decimal "credit", precision: 10
    t.decimal "debit", precision: 10
    t.float "max_amount"
    t.float "max_credit"
    t.string "new_column_name"
    t.string "code"
    t.integer "supplier_id"
    t.datetime "deleted_at", precision: nil
    t.index ["account_id"], name: "index_expense_entries_on_account_id"
    t.index ["deleted_at", "created_at"], name: "idx_expense_entries_deleted_created"
    t.index ["deleted_at", "updated_at"], name: "idx_expense_entries_deleted_updated"
    t.index ["deleted_at"], name: "index_expense_entries_on_deleted_at"
    t.index ["expense_id"], name: "index_expense_entries_on_expense_id"
    t.index ["expense_type_id"], name: "index_expense_entries_on_expense_type_id"
    t.index ["expenseable_type", "expenseable_id"], name: "index_expense_entries_on_expenseable_type_and_expenseable_id"
    t.index ["supplier_id"], name: "index_expense_entries_on_supplier_id"
  end

  create_table "expense_entry_vouchers", charset: "utf8mb4", collation: "utf8mb4_unicode_ci", force: :cascade do |t|
    t.float "amount"
    t.text "comment"
    t.integer "status"
    t.bigint "expense_voucher_id"
    t.bigint "expense_type_id"
    t.string "expenseable_type"
    t.bigint "expenseable_id"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.string "new_column_name"
    t.string "code"
    t.decimal "credit", precision: 15, scale: 2
    t.decimal "debit", precision: 15, scale: 2
    t.datetime "deleted_at", precision: nil
    t.index ["deleted_at"], name: "index_expense_entry_vouchers_on_deleted_at"
    t.index ["expense_type_id"], name: "index_expense_entry_vouchers_on_expense_type_id"
    t.index ["expense_voucher_id"], name: "index_expense_entry_vouchers_on_expense_voucher_id"
    t.index ["expenseable_type", "expenseable_id"], name: "index_expense_entry_vouchers_on_expenseable"
  end

  create_table "expense_types", id: :integer, charset: "utf8mb4", collation: "utf8mb4_unicode_ci", options: "ENGINE=InnoDB ROW_FORMAT=DYNAMIC", force: :cascade do |t|
    t.string "title"
    t.text "comment"
    t.datetime "created_at", precision: nil, null: false
    t.datetime "updated_at", precision: nil, null: false
    t.string "code"
    t.datetime "deleted_at", precision: nil
    t.integer "parent_id"
    t.index ["deleted_at"], name: "index_expense_types_on_deleted_at"
    t.index ["parent_id", "title"], name: "index_expense_types_on_parent_id_and_title", unique: true
    t.index ["parent_id"], name: "index_expense_types_on_parent_id"
  end

  create_table "expense_vouchers", charset: "utf8mb4", collation: "utf8mb4_unicode_ci", force: :cascade do |t|
    t.float "amount"
    t.text "comment"
    t.bigint "expense_type_id"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.string "new_column_name"
    t.string "code"
    t.datetime "deleted_at", precision: nil
    t.index ["deleted_at"], name: "index_expense_vouchers_on_deleted_at"
    t.index ["expense_type_id"], name: "index_expense_vouchers_on_expense_type_id"
  end

  create_table "expenses", id: :integer, charset: "utf8mb4", collation: "utf8mb4_unicode_ci", options: "ENGINE=InnoDB ROW_FORMAT=DYNAMIC", force: :cascade do |t|
    t.decimal "expense", precision: 10
    t.text "comment"
    t.integer "expense_type_id"
    t.datetime "created_at", precision: nil, null: false
    t.datetime "updated_at", precision: nil, null: false
    t.integer "account_id"
    t.decimal "credit", precision: 10
    t.decimal "debit", precision: 10
    t.bigint "expense_voucher_id"
    t.integer "max_expense"
    t.string "new_column_name"
    t.string "code"
    t.datetime "deleted_at", precision: nil
    t.integer "supplier_id"
    t.index ["account_id"], name: "index_expenses_on_account_id"
    t.index ["deleted_at"], name: "index_expenses_on_deleted_at"
    t.index ["expense_type_id"], name: "index_expenses_on_expense_type_id"
    t.index ["expense_voucher_id"], name: "index_expenses_on_expense_voucher_id"
    t.index ["supplier_id"], name: "index_expenses_on_supplier_id"
  end

  create_table "facebook_accounts", charset: "utf8mb4", collation: "utf8mb4_unicode_ci", force: :cascade do |t|
    t.string "company", null: false
    t.string "fb_user_id", null: false
    t.string "name"
    t.string "picture_url", limit: 1024
    t.text "access_token_ciphertext"
    t.datetime "token_expires_at"
    t.integer "connected_by_id"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["company", "fb_user_id"], name: "index_facebook_accounts_on_company_and_fb_user_id", unique: true
  end

  create_table "follow_ups", charset: "utf8mb4", collation: "utf8mb4_unicode_ci", force: :cascade do |t|
    t.string "reminder_type"
    t.string "task_type"
    t.string "priority"
    t.integer "assigned_to_id"
    t.integer "created_by"
    t.datetime "date", precision: nil
    t.string "followable_type"
    t.bigint "followable_id"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.text "comment"
    t.boolean "is_read", default: false
    t.boolean "is_complete", default: false
    t.string "new_column_name"
    t.string "code"
    t.bigint "task_type_id"
    t.datetime "deleted_at", precision: nil
    t.index ["deleted_at"], name: "index_follow_ups_on_deleted_at"
    t.index ["followable_type", "followable_id", "date"], name: "index_follow_ups_lead_and_date"
    t.index ["followable_type", "followable_id"], name: "index_follow_ups_on_followable"
    t.index ["task_type_id"], name: "index_follow_ups_on_task_type_id"
  end

  create_table "gates", charset: "utf8mb4", collation: "utf8mb4_unicode_ci", options: "ENGINE=InnoDB ROW_FORMAT=DYNAMIC", force: :cascade do |t|
    t.datetime "pather_from", precision: nil
    t.datetime "pather_to", precision: nil
    t.datetime "kharkar_from", precision: nil
    t.datetime "kharkar_to", precision: nil
    t.datetime "bhari_from", precision: nil
    t.datetime "bhari_to", precision: nil
    t.datetime "jalai_from", precision: nil
    t.datetime "jalai_to", precision: nil
    t.datetime "nakasi_from", precision: nil
    t.datetime "nakasi_to", precision: nil
    t.text "comment"
    t.decimal "pather_cost", precision: 10
    t.decimal "kharkar_cost", precision: 10
    t.decimal "jalai_cost", precision: 10
    t.decimal "nakasi_cost", precision: 10
    t.datetime "created_at", precision: nil, null: false
    t.datetime "updated_at", precision: nil, null: false
    t.datetime "purchase_from", precision: nil
    t.datetime "purchase_to", precision: nil
    t.datetime "sale_from", precision: nil
    t.datetime "sale_to", precision: nil
    t.datetime "expense_from", precision: nil
    t.datetime "expense_to", precision: nil
    t.datetime "salary_from", precision: nil
    t.datetime "salary_to", precision: nil
    t.string "new_column_name"
    t.string "code"
  end

  create_table "google_accounts", charset: "utf8mb4", collation: "utf8mb4_unicode_ci", force: :cascade do |t|
    t.string "company", null: false
    t.string "google_user_id", null: false
    t.string "email"
    t.string "name"
    t.string "picture_url", limit: 1024
    t.text "refresh_token_ciphertext"
    t.text "access_token_ciphertext"
    t.datetime "access_token_expires_at"
    t.integer "connected_by_id"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["company", "google_user_id"], name: "index_google_accounts_on_company_and_google_user_id", unique: true
  end

  create_table "helps", charset: "utf8mb4", collation: "utf8mb4_unicode_ci", force: :cascade do |t|
    t.string "controller"
    t.string "function"
    t.string "page"
    t.string "system_link"
    t.json "help_links"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.string "new_column_name"
    t.string "code"
  end

  create_table "import_mappings", charset: "utf8mb4", collation: "utf8mb4_unicode_ci", force: :cascade do |t|
    t.string "table_name"
    t.json "included_fields"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.string "new_column_name"
    t.string "code"
  end

  create_table "investments", id: :integer, charset: "utf8mb4", collation: "utf8mb4_unicode_ci", options: "ENGINE=InnoDB ROW_FORMAT=DYNAMIC", force: :cascade do |t|
    t.decimal "debit", precision: 10
    t.text "comment"
    t.datetime "created_at", precision: nil, null: false
    t.datetime "updated_at", precision: nil, null: false
    t.integer "account_id"
    t.decimal "credit", precision: 10
    t.string "new_column_name"
    t.string "code"
    t.index ["account_id"], name: "index_investments_on_account_id"
  end

  create_table "item_types", id: :integer, charset: "utf8mb4", collation: "utf8mb4_unicode_ci", options: "ENGINE=InnoDB ROW_FORMAT=DYNAMIC", force: :cascade do |t|
    t.string "title"
    t.string "code"
    t.text "comment"
    t.datetime "created_at", precision: nil, null: false
    t.datetime "updated_at", precision: nil, null: false
    t.string "type"
    t.datetime "deleted_at", precision: nil
    t.integer "group"
    t.index ["deleted_at"], name: "index_item_types_on_deleted_at"
  end

  create_table "items", id: :integer, charset: "utf8mb4", collation: "utf8mb4_unicode_ci", options: "ENGINE=InnoDB ROW_FORMAT=DYNAMIC", force: :cascade do |t|
    t.integer "item_type_id"
    t.string "title"
    t.string "code"
    t.integer "minimum"
    t.integer "optimal"
    t.integer "maximun"
    t.text "comment"
    t.integer "status"
    t.integer "purchase_type"
    t.datetime "created_at", precision: nil, null: false
    t.datetime "updated_at", precision: nil, null: false
    t.integer "quantity_type"
    t.integer "weight_type"
    t.float "stock"
    t.float "cost"
    t.float "sale"
    t.string "location"
    t.float "measurement_quantity"
    t.bigint "product_group_id"
    t.integer "product_category_id"
    t.integer "product_sub_category_id"
    t.string "new_column_name"
    t.datetime "deleted_at", precision: nil
    t.index ["deleted_at"], name: "index_items_on_deleted_at"
    t.index ["item_type_id"], name: "index_items_on_item_type_id"
    t.index ["product_category_id"], name: "index_items_on_product_category_id"
    t.index ["product_group_id"], name: "index_items_on_product_group_id"
    t.index ["product_sub_category_id"], name: "index_items_on_product_sub_category_id"
  end

  create_table "keepr_accounts", id: :integer, charset: "utf8mb4", collation: "utf8mb4_unicode_ci", force: :cascade do |t|
    t.integer "number", null: false
    t.string "ancestry"
    t.string "name", null: false
    t.integer "kind", null: false
    t.integer "keepr_group_id"
    t.string "accountable_type"
    t.integer "accountable_id"
    t.integer "keepr_tax_id"
    t.datetime "created_at", precision: nil
    t.datetime "updated_at", precision: nil
    t.string "code"
    t.integer "parent_id"
    t.json "extra_settings"
    t.text "comment"
    t.datetime "deleted_at", precision: nil
    t.index ["accountable_type", "accountable_id"], name: "index_keepr_accounts_on_accountable"
    t.index ["ancestry"], name: "index_keepr_accounts_on_ancestry"
    t.index ["deleted_at"], name: "index_keepr_accounts_on_deleted_at"
    t.index ["keepr_group_id"], name: "index_keepr_accounts_on_keepr_group_id"
    t.index ["keepr_tax_id"], name: "index_keepr_accounts_on_keepr_tax_id"
    t.index ["number"], name: "index_keepr_accounts_on_number"
  end

  create_table "keepr_cost_centers", id: :integer, charset: "utf8mb4", collation: "utf8mb4_unicode_ci", force: :cascade do |t|
    t.string "number", null: false
    t.string "name", null: false
    t.text "note"
  end

  create_table "keepr_groups", id: :integer, charset: "utf8mb4", collation: "utf8mb4_unicode_ci", force: :cascade do |t|
    t.integer "target", null: false
    t.string "number"
    t.string "name", null: false
    t.boolean "is_result", default: false, null: false
    t.string "ancestry"
    t.index ["ancestry"], name: "index_keepr_groups_on_ancestry"
  end

  create_table "keepr_journals", id: :integer, charset: "utf8mb4", collation: "utf8mb4_unicode_ci", force: :cascade do |t|
    t.string "number"
    t.date "date", null: false
    t.string "subject"
    t.string "accountable_type"
    t.integer "accountable_id"
    t.text "note"
    t.boolean "permanent", default: false, null: false
    t.datetime "created_at", precision: nil
    t.datetime "updated_at", precision: nil
    t.datetime "deleted_at", precision: nil
    t.index ["accountable_type", "accountable_id"], name: "index_keepr_journals_on_accountable"
    t.index ["date"], name: "index_keepr_journals_on_date"
    t.index ["deleted_at"], name: "index_keepr_journals_on_deleted_at"
  end

  create_table "keepr_postings", id: :integer, charset: "utf8mb4", collation: "utf8mb4_unicode_ci", force: :cascade do |t|
    t.integer "keepr_account_id", null: false
    t.integer "keepr_journal_id", null: false
    t.decimal "amount", precision: 8, scale: 2, null: false
    t.integer "keepr_cost_center_id"
    t.string "accountable_type"
    t.integer "accountable_id"
    t.index ["accountable_type", "accountable_id"], name: "index_keepr_postings_on_accountable"
    t.index ["keepr_account_id"], name: "index_keepr_postings_on_keepr_account_id"
    t.index ["keepr_cost_center_id"], name: "index_keepr_postings_on_keepr_cost_center_id"
    t.index ["keepr_journal_id"], name: "index_keepr_postings_on_keepr_journal_id"
  end

  create_table "keepr_taxes", id: :integer, charset: "utf8mb4", collation: "utf8mb4_unicode_ci", force: :cascade do |t|
    t.string "name", null: false
    t.string "description"
    t.decimal "value", precision: 8, scale: 2, null: false
    t.integer "keepr_account_id", null: false
    t.index ["keepr_account_id"], name: "index_keepr_taxes_on_keepr_account_id"
  end

  create_table "lead_flow_runs", charset: "utf8mb4", collation: "utf8mb4_unicode_ci", force: :cascade do |t|
    t.bigint "lead_flow_id", null: false
    t.string "company", null: false
    t.string "leadgen_id", null: false
    t.string "form_id"
    t.string "ad_id"
    t.string "source", limit: 16, default: "webhook", null: false
    t.string "status", limit: 16, default: "queued", null: false
    t.integer "lead_id"
    t.string "lead_name"
    t.json "answers"
    t.json "meta"
    t.text "error"
    t.integer "attempts", default: 0, null: false
    t.datetime "lead_created_at"
    t.datetime "finished_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["company", "status"], name: "index_lead_flow_runs_on_company_and_status"
    t.index ["lead_flow_id", "created_at"], name: "index_lead_flow_runs_on_lead_flow_id_and_created_at"
    t.index ["lead_flow_id", "leadgen_id"], name: "index_lead_flow_runs_on_lead_flow_id_and_leadgen_id", unique: true
  end

  create_table "lead_flows", charset: "utf8mb4", collation: "utf8mb4_unicode_ci", force: :cascade do |t|
    t.string "company", null: false
    t.string "name", null: false
    t.string "status", limit: 16, default: "draft", null: false
    t.bigint "facebook_account_id"
    t.string "page_id"
    t.string "page_name"
    t.string "page_picture_url", limit: 1024
    t.text "page_access_token_ciphertext"
    t.string "form_id"
    t.string "form_name"
    t.json "questions"
    t.json "field_mapping"
    t.json "settings"
    t.integer "created_by_id"
    t.integer "runs_count", default: 0, null: false
    t.integer "leads_created_count", default: 0, null: false
    t.datetime "last_run_at"
    t.datetime "activated_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["company"], name: "index_lead_flows_on_company"
    t.index ["page_id", "status"], name: "index_lead_flows_on_page_id_and_status"
  end

  create_table "lead_projects", charset: "utf8mb4", collation: "utf8mb4_unicode_ci", force: :cascade do |t|
    t.string "title"
    t.string "code"
    t.text "comment"
    t.datetime "deleted_at", precision: nil
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["deleted_at"], name: "index_lead_projects_on_deleted_at"
  end

  create_table "lead_sources", charset: "utf8mb4", collation: "utf8mb4_unicode_ci", force: :cascade do |t|
    t.string "title"
    t.string "code"
    t.text "comment"
    t.datetime "deleted_at", precision: nil
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["deleted_at"], name: "index_lead_sources_on_deleted_at"
  end

  create_table "lead_statuses", charset: "utf8mb4", collation: "utf8mb4_unicode_ci", force: :cascade do |t|
    t.string "title"
    t.string "code"
    t.text "comment"
    t.datetime "deleted_at", precision: nil
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.integer "position"
    t.index ["deleted_at"], name: "index_lead_statuses_on_deleted_at"
  end

  create_table "leads", charset: "utf8mb4", collation: "utf8mb4_unicode_ci", force: :cascade do |t|
    t.bigint "deal_type_id"
    t.bigint "lead_project_id"
    t.integer "assigned_to_id"
    t.bigint "lead_status_id"
    t.bigint "client_status_id"
    t.bigint "lead_source_id"
    t.string "code"
    t.string "cnic"
    t.string "name"
    t.integer "status"
    t.string "occupation"
    t.text "ntn"
    t.string "father"
    t.string "nom_name"
    t.string "nom_father"
    t.string "nom_cnic"
    t.string "nom_relation"
    t.json "cms_data"
    t.datetime "deleted_at", precision: nil
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.datetime "assigned_at", precision: nil
    t.decimal "board_position", precision: 24, scale: 10
    t.index ["assigned_at"], name: "index_leads_on_assigned_at"
    t.index ["assigned_to_id", "created_at"], name: "index_leads_on_assigned_to_id_and_created_at"
    t.index ["assigned_to_id"], name: "index_leads_on_assigned_to_id"
    t.index ["client_status_id"], name: "index_leads_on_client_status_id"
    t.index ["created_at"], name: "index_leads_on_created_at"
    t.index ["deal_type_id"], name: "index_leads_on_deal_type_id"
    t.index ["deleted_at"], name: "index_leads_on_deleted_at"
    t.index ["lead_project_id"], name: "index_leads_on_lead_project_id"
    t.index ["lead_source_id"], name: "index_leads_on_lead_source_id"
    t.index ["lead_status_id", "board_position"], name: "index_leads_on_lead_status_id_and_board_position"
    t.index ["lead_status_id"], name: "index_leads_on_lead_status_id"
  end

  create_table "ledger_books", id: :integer, charset: "utf8mb4", collation: "utf8mb4_unicode_ci", options: "ENGINE=InnoDB ROW_FORMAT=DYNAMIC", force: :cascade do |t|
    t.integer "sys_user_id"
    t.decimal "debit", precision: 15, scale: 5
    t.decimal "credit", precision: 15, scale: 5
    t.decimal "balance", precision: 15, scale: 5
    t.text "comment"
    t.datetime "created_at", precision: nil, null: false
    t.datetime "updated_at", precision: nil, null: false
    t.integer "purchase_sale_detail_id"
    t.integer "account_id"
    t.bigint "order_id"
    t.integer "status"
    t.text "bank_detail"
    t.integer "payment_method"
    t.text "payment_detail"
    t.float "max_credit"
    t.float "max_debit"
    t.integer "transfer_entry_id"
    t.string "new_column_name"
    t.string "code"
    t.datetime "deleted_at", precision: nil
    t.string "received_by"
    t.integer "sale_other_payment"
    t.bigint "purchase_id"
    t.bigint "sale_id"
    t.bigint "sale_return_id"
    t.bigint "purchase_return_id"
    t.bigint "order_inward_id"
    t.bigint "order_outward_id"
    t.bigint "cold_storage_inward_id"
    t.bigint "cold_storage_outward_id"
    t.bigint "settlement_id"
    t.bigint "sale_deposit_id"
    t.bigint "sale_order_id"
    t.bigint "purchase_order_id"
    t.bigint "purchase_deposit_id"
    t.bigint "sale_return_deposit_id"
    t.bigint "purchase_return_deposit_id"
    t.bigint "settlement_deposit_id"
    t.index ["account_id"], name: "index_ledger_books_on_account_id"
    t.index ["cold_storage_inward_id"], name: "index_ledger_books_on_cold_storage_inward_id"
    t.index ["cold_storage_outward_id"], name: "index_ledger_books_on_cold_storage_outward_id"
    t.index ["deleted_at", "created_at"], name: "idx_ledger_books_deleted_created"
    t.index ["deleted_at", "updated_at"], name: "idx_ledger_books_deleted_updated"
    t.index ["deleted_at"], name: "index_ledger_books_on_deleted_at"
    t.index ["order_id"], name: "index_ledger_books_on_order_id"
    t.index ["order_inward_id"], name: "index_ledger_books_on_order_inward_id"
    t.index ["order_outward_id"], name: "index_ledger_books_on_order_outward_id"
    t.index ["purchase_deposit_id"], name: "index_ledger_books_on_purchase_deposit_id"
    t.index ["purchase_id"], name: "index_ledger_books_on_purchase_id"
    t.index ["purchase_order_id"], name: "index_ledger_books_on_purchase_order_id"
    t.index ["purchase_return_deposit_id"], name: "index_ledger_books_on_purchase_return_deposit_id"
    t.index ["purchase_return_id"], name: "index_ledger_books_on_purchase_return_id"
    t.index ["purchase_sale_detail_id"], name: "index_ledger_books_on_purchase_sale_detail_id"
    t.index ["sale_deposit_id"], name: "index_ledger_books_on_sale_deposit_id"
    t.index ["sale_id"], name: "index_ledger_books_on_sale_id"
    t.index ["sale_order_id"], name: "index_ledger_books_on_sale_order_id"
    t.index ["sale_return_deposit_id"], name: "index_ledger_books_on_sale_return_deposit_id"
    t.index ["sale_return_id"], name: "index_ledger_books_on_sale_return_id"
    t.index ["settlement_deposit_id"], name: "index_ledger_books_on_settlement_deposit_id"
    t.index ["settlement_id"], name: "index_ledger_books_on_settlement_id"
    t.index ["sys_user_id"], name: "index_ledger_books_on_sys_user_id"
  end

  create_table "links", charset: "utf8mb4", collation: "utf8mb4_unicode_ci", options: "ENGINE=InnoDB ROW_FORMAT=DYNAMIC", force: :cascade do |t|
    t.string "linkable_type"
    t.bigint "linkable_id"
    t.text "qrcode"
    t.text "brcode"
    t.text "href"
    t.text "title"
    t.datetime "created_at", precision: nil, null: false
    t.datetime "updated_at", precision: nil, null: false
    t.string "new_column_name"
    t.string "code"
    t.index ["linkable_type", "linkable_id"], name: "index_links_on_linkable"
  end

  create_table "loans", charset: "utf8mb4", collation: "utf8mb4_unicode_ci", force: :cascade do |t|
    t.decimal "debit", precision: 10
    t.decimal "credit", precision: 10
    t.text "comment"
    t.bigint "account_id"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.string "new_column_name"
    t.string "code"
    t.index ["account_id"], name: "index_loans_on_account_id"
  end

  create_table "maintenances", charset: "utf8mb4", collation: "utf8mb4_unicode_ci", force: :cascade do |t|
    t.string "staff_name"
    t.string "item"
    t.string "range"
    t.string "product_change"
    t.text "comment"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.string "new_column_name"
    t.string "code"
    t.bigint "account_id"
    t.decimal "debit", precision: 15, scale: 2
    t.index ["account_id"], name: "index_maintenances_on_account_id"
  end

  create_table "map_columns", charset: "utf8mb4", collation: "utf8mb4_unicode_ci", force: :cascade do |t|
    t.string "table_column"
    t.string "mapping_column"
    t.string "table_name"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.string "new_column_name"
    t.string "code"
  end

  create_table "map_images", charset: "utf8mb4", collation: "utf8mb4_unicode_ci", force: :cascade do |t|
    t.string "name"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.float "point1_longitude"
    t.float "point1_latitude"
    t.float "point2_longitude"
    t.float "point2_latitude"
    t.float "point3_longitude"
    t.float "point3_latitude"
    t.float "point4_longitude"
    t.float "point4_latitude"
    t.boolean "enable_feature"
    t.json "coordinates"
    t.string "new_column_name"
    t.string "code"
  end

  create_table "markers", charset: "utf8mb4", collation: "utf8mb4_unicode_ci", force: :cascade do |t|
    t.text "comment"
    t.float "latitude"
    t.float "longitude"
    t.bigint "product_id"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.string "new_column_name"
    t.string "code"
    t.index ["product_id"], name: "index_markers_on_product_id"
  end

  create_table "materials", id: :integer, charset: "utf8mb4", collation: "utf8mb4_unicode_ci", options: "ENGINE=InnoDB ROW_FORMAT=DYNAMIC", force: :cascade do |t|
    t.integer "production_id"
    t.integer "item_id"
    t.integer "product_id"
    t.float "cost_price"
    t.float "sale_price"
    t.float "total_cost_price"
    t.float "total_sale_price"
    t.float "quantity"
    t.text "comment"
    t.integer "status"
    t.datetime "created_at", precision: nil, null: false
    t.datetime "updated_at", precision: nil, null: false
    t.string "new_column_name"
    t.string "code"
    t.index ["item_id"], name: "index_materials_on_item_id"
    t.index ["product_id"], name: "index_materials_on_product_id"
    t.index ["production_id"], name: "index_materials_on_production_id"
  end

  create_table "notes", charset: "utf8mb4", collation: "utf8mb4_unicode_ci", force: :cascade do |t|
    t.text "message"
    t.integer "assigned_to_id"
    t.integer "created_by"
    t.string "notable_type"
    t.bigint "notable_id"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.string "new_column_name"
    t.string "code"
    t.datetime "deleted_at", precision: nil
    t.index ["deleted_at"], name: "index_notes_on_deleted_at"
    t.index ["notable_type", "notable_id", "created_at"], name: "index_notes_lead_notable_and_created_at"
    t.index ["notable_type", "notable_id"], name: "index_notes_on_notable"
  end

  create_table "operator_cash_entries", charset: "utf8mb4", collation: "utf8mb4_0900_ai_ci", force: :cascade do |t|
    t.integer "entry_type", null: false
    t.decimal "amount", precision: 12, scale: 2, null: false
    t.date "entry_date", null: false
    t.string "description", null: false
    t.string "category"
    t.string "payment_method"
    t.string "reference"
    t.text "notes"
    t.bigint "created_by_id"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["category"], name: "index_operator_cash_entries_on_category"
    t.index ["entry_date"], name: "index_operator_cash_entries_on_entry_date"
    t.index ["entry_type"], name: "index_operator_cash_entries_on_entry_type"
  end

  create_table "order_inward_items", charset: "utf8mb4", collation: "utf8mb4_unicode_ci", force: :cascade do |t|
    t.bigint "order_inward_id"
    t.bigint "product_id"
    t.bigint "item_id"
    t.float "quantity"
    t.string "marka"
    t.string "builty_no"
    t.string "vehicle_no"
    t.string "challan_no"
    t.float "cost_price"
    t.float "sale_price"
    t.float "total_cost_price"
    t.float "total_sale_price"
    t.integer "status"
    t.text "comment"
    t.bigint "legacy_id"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["legacy_id"], name: "index_order_inward_items_on_legacy_id"
    t.index ["order_inward_id"], name: "index_order_inward_items_on_order_inward_id"
    t.index ["product_id", "marka", "challan_no"], name: "index_order_inward_items_on_lot"
    t.index ["product_id"], name: "index_order_inward_items_on_product_id"
  end

  create_table "order_inwards", charset: "utf8mb4", collation: "utf8mb4_unicode_ci", force: :cascade do |t|
    t.bigint "sys_user_id"
    t.bigint "account_id"
    t.integer "voucher_id"
    t.float "total_bill"
    t.float "amount"
    t.float "discount_price"
    t.integer "status"
    t.text "comment"
    t.text "external_comments"
    t.float "carriage"
    t.float "loading"
    t.integer "with_gst"
    t.integer "payment_method"
    t.text "bank_detail"
    t.string "guid"
    t.bigint "legacy_id"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.datetime "deleted_at", precision: nil
    t.index ["account_id"], name: "index_order_inwards_on_account_id"
    t.index ["deleted_at"], name: "index_order_inwards_on_deleted_at"
    t.index ["legacy_id"], name: "index_order_inwards_on_legacy_id"
    t.index ["sys_user_id"], name: "index_order_inwards_on_sys_user_id"
  end

  create_table "order_items", charset: "utf8mb4", collation: "utf8mb4_unicode_ci", options: "ENGINE=InnoDB ROW_FORMAT=DYNAMIC", force: :cascade do |t|
    t.bigint "order_id"
    t.bigint "product_id"
    t.bigint "item_id"
    t.float "quantity"
    t.float "cost_price"
    t.float "sale_price"
    t.float "total_cost_price"
    t.float "total_sale_price"
    t.integer "status"
    t.text "comment"
    t.integer "transaction_type"
    t.float "discount_price"
    t.integer "purchase_sale_type"
    t.datetime "expiry_date", precision: nil
    t.datetime "created_at", precision: nil, null: false
    t.datetime "updated_at", precision: nil, null: false
    t.float "marla"
    t.float "square_feet"
    t.decimal "gst", precision: 15, scale: 2
    t.decimal "gst_amount", precision: 15, scale: 2
    t.float "extra_expence"
    t.string "marka"
    t.string "vehicle_no"
    t.string "builty_no"
    t.string "challan_no"
    t.string "new_column_name"
    t.string "code"
    t.date "inward_date"
    t.index ["item_id"], name: "index_order_items_on_item_id"
    t.index ["order_id"], name: "index_order_items_on_order_id"
    t.index ["product_id"], name: "index_order_items_on_product_id"
  end

  create_table "order_outward_items", charset: "utf8mb4", collation: "utf8mb4_unicode_ci", force: :cascade do |t|
    t.bigint "order_outward_id"
    t.bigint "product_id"
    t.bigint "item_id"
    t.float "quantity"
    t.string "marka"
    t.string "builty_no"
    t.string "vehicle_no"
    t.string "challan_no"
    t.float "cost_price"
    t.float "sale_price"
    t.float "total_cost_price"
    t.float "total_sale_price"
    t.integer "status"
    t.text "comment"
    t.bigint "legacy_id"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["legacy_id"], name: "index_order_outward_items_on_legacy_id"
    t.index ["order_outward_id"], name: "index_order_outward_items_on_order_outward_id"
    t.index ["product_id", "marka", "challan_no"], name: "index_order_outward_items_on_lot"
    t.index ["product_id"], name: "index_order_outward_items_on_product_id"
  end

  create_table "order_outwards", charset: "utf8mb4", collation: "utf8mb4_unicode_ci", force: :cascade do |t|
    t.bigint "sys_user_id"
    t.bigint "account_id"
    t.integer "voucher_id"
    t.float "total_bill"
    t.float "amount"
    t.float "discount_price"
    t.integer "status"
    t.text "comment"
    t.text "external_comments"
    t.float "carriage"
    t.float "loading"
    t.integer "with_gst"
    t.integer "payment_method"
    t.text "bank_detail"
    t.string "guid"
    t.bigint "legacy_id"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.datetime "deleted_at", precision: nil
    t.index ["account_id"], name: "index_order_outwards_on_account_id"
    t.index ["deleted_at"], name: "index_order_outwards_on_deleted_at"
    t.index ["legacy_id"], name: "index_order_outwards_on_legacy_id"
    t.index ["sys_user_id"], name: "index_order_outwards_on_sys_user_id"
  end

  create_table "orders", charset: "utf8mb4", collation: "utf8mb4_unicode_ci", options: "ENGINE=InnoDB ROW_FORMAT=DYNAMIC", force: :cascade do |t|
    t.bigint "sys_user_id"
    t.integer "transaction_type"
    t.float "total_bill"
    t.float "amount"
    t.float "discount_price"
    t.integer "status"
    t.text "comment"
    t.integer "voucher_id"
    t.bigint "account_id"
    t.float "carriage"
    t.float "loading"
    t.datetime "created_at", precision: nil, null: false
    t.datetime "updated_at", precision: nil, null: false
    t.integer "with_gst"
    t.text "bank_detail"
    t.integer "payment_method"
    t.text "payment_detail"
    t.string "guid"
    t.text "external_comments"
    t.string "form_no"
    t.string "new_column_name"
    t.string "code"
    t.datetime "deleted_at", precision: nil
    t.boolean "show_possession_date", default: true, null: false
    t.index ["account_id"], name: "index_orders_on_account_id"
    t.index ["deleted_at", "created_at"], name: "idx_orders_deleted_created"
    t.index ["deleted_at"], name: "index_orders_on_deleted_at"
    t.index ["sys_user_id"], name: "index_orders_on_sys_user_id"
  end

  create_table "parking_sites", charset: "utf8mb4", collation: "utf8mb4_unicode_ci", force: :cascade do |t|
    t.string "company"
    t.string "status"
    t.string "vehicle_no"
    t.string "validity"
    t.string "parking_level"
    t.date "pass_start"
    t.date "pass_end"
    t.string "vehicle_1"
    t.string "vehicle_2"
    t.string "vehicle_3"
    t.string "vehicle_4"
    t.string "vehicle_5"
    t.string "vehicle_6"
    t.string "vehicle_7"
    t.string "vehicle_8"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.string "new_column_name"
    t.string "code"
  end

  create_table "payments", id: :integer, charset: "utf8mb4", collation: "utf8mb4_unicode_ci", options: "ENGINE=InnoDB ROW_FORMAT=DYNAMIC", force: :cascade do |t|
    t.decimal "debit", precision: 15, scale: 5
    t.decimal "credit", precision: 15, scale: 5
    t.integer "account_id"
    t.string "paymentable_type"
    t.integer "paymentable_id"
    t.decimal "amount", precision: 15, scale: 5
    t.integer "status"
    t.text "comment"
    t.datetime "created_at", precision: nil, null: false
    t.datetime "updated_at", precision: nil, null: false
    t.integer "confirmable"
    t.integer "confirmed_by"
    t.datetime "confirmed_at", precision: nil
    t.float "max_debit"
    t.float "max_credit"
    t.integer "transaction_type"
    t.integer "transfer_id"
    t.string "new_column_name"
    t.string "code"
    t.datetime "deleted_at", precision: nil
    t.datetime "transaction_at", precision: nil
    t.string "payment_balance"
    t.index ["account_id"], name: "index_payments_on_account_id"
    t.index ["deleted_at", "created_at"], name: "idx_payments_deleted_created"
    t.index ["deleted_at"], name: "index_payments_on_deleted_at"
    t.index ["paymentable_type", "paymentable_id"], name: "index_payments_on_paymentable"
  end

  create_table "pdf_template_elements", charset: "utf8mb4", collation: "utf8mb4_unicode_ci", force: :cascade do |t|
    t.string "title"
    t.bigint "pdf_template_id"
    t.text "content"
    t.text "comment"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.string "new_column_name"
    t.string "code"
    t.datetime "deleted_at", precision: nil
    t.index ["deleted_at"], name: "index_pdf_template_elements_on_deleted_at"
    t.index ["pdf_template_id"], name: "index_pdf_template_elements_on_pdf_template_id"
  end

  create_table "pdf_templates", charset: "utf8mb4", collation: "utf8mb4_unicode_ci", force: :cascade do |t|
    t.string "title"
    t.string "table_name"
    t.text "content"
    t.text "comment"
    t.string "method_name"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.json "extra_settings"
    t.text "instruction"
    t.json "default_content"
    t.string "new_column_name"
    t.string "code"
    t.datetime "deleted_at", precision: nil
    t.index ["deleted_at"], name: "index_pdf_templates_on_deleted_at"
  end

  create_table "plot_divisions", charset: "utf8mb4", collation: "utf8mb4_unicode_ci", force: :cascade do |t|
    t.integer "owner_id"
    t.integer "first_owner_id"
    t.integer "first_owner_marla"
    t.integer "first_owner_sqft"
    t.integer "second_owner_id"
    t.integer "second_owner_marla"
    t.integer "second_owner_sqft"
    t.text "comment"
    t.string "division_type"
    t.string "plot_division_able_type", null: false
    t.bigint "plot_division_able_id", null: false
    t.float "division_fee"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.string "new_column_name"
    t.string "code"
    t.index ["plot_division_able_type", "plot_division_able_id"], name: "index_plot_divisions_on_plot_division_able"
  end

  create_table "plot_map_images", charset: "utf8mb4", collation: "utf8mb4_unicode_ci", force: :cascade do |t|
    t.float "point1_longitude"
    t.float "point1_latitude"
    t.float "point2_longitude"
    t.float "point2_latitude"
    t.float "point3_longitude"
    t.float "point3_latitude"
    t.float "point4_longitude"
    t.float "point4_latitude"
    t.string "name"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.string "new_column_name"
    t.string "code"
  end

  create_table "pool_members", charset: "utf8mb4", collation: "utf8mb4_0900_ai_ci", force: :cascade do |t|
    t.bigint "pool_id", null: false
    t.bigint "user_id", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["pool_id", "user_id"], name: "index_pool_members_on_pool_and_user", unique: true
    t.index ["pool_id"], name: "index_pool_members_on_pool_id"
    t.index ["user_id"], name: "index_pool_members_on_user_id"
  end

  create_table "pools", charset: "utf8mb4", collation: "utf8mb4_0900_ai_ci", force: :cascade do |t|
    t.string "name", null: false
    t.bigint "lead_project_id"
    t.bigint "manager_id"
    t.text "comment"
    t.string "code"
    t.datetime "deleted_at", precision: nil
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.integer "rule", default: 0, null: false
    t.integer "status", default: 0, null: false
    t.integer "assign_cursor", default: 0, null: false
    t.index ["deleted_at"], name: "index_pools_on_deleted_at"
    t.index ["lead_project_id"], name: "index_pools_on_lead_project_id"
    t.index ["manager_id"], name: "index_pools_on_manager_id"
  end

  create_table "pos_settings", id: :integer, charset: "utf8mb4", collation: "utf8mb4_unicode_ci", options: "ENGINE=InnoDB ROW_FORMAT=DYNAMIC", force: :cascade do |t|
    t.string "name", null: false
    t.string "display_name"
    t.string "phone"
    t.string "logo"
    t.text "address"
    t.datetime "created_at", precision: nil, null: false
    t.datetime "updated_at", precision: nil, null: false
    t.integer "sys_type"
    t.bigint "account_id"
    t.datetime "expiry_date", precision: nil
    t.text "invoice_note"
    t.integer "pdf_margin_top", default: 0
    t.integer "pdf_margin_right", default: 0
    t.integer "pdf_margin_bottom", default: 0
    t.integer "pdf_margin_left", default: 0
    t.string "purchase_sale_detail_show_page_size", default: "A4"
    t.integer "purchase_sale_detail_show_line_height", default: 20
    t.boolean "header", default: true
    t.boolean "footer", default: true
    t.string "header_logo_placement", default: "logo_disable_text_center"
    t.string "footer_address_placement", default: "center"
    t.string "logo_hieght", default: "200"
    t.string "logo_width", default: "200"
    t.string "header_hieght", default: "50"
    t.boolean "multi_language", default: false
    t.string "title_padding", default: "10"
    t.text "website"
    t.text "gst"
    t.text "ntn"
    t.text "title_style"
    t.text "image_style"
    t.text "header_style"
    t.text "footer_style"
    t.boolean "is_sms", default: false
    t.boolean "is_qr", default: false
    t.text "sms_user"
    t.text "sms_pass"
    t.text "sms_mask"
    t.json "sms_templates"
    t.string "company_mask"
    t.json "qr_links"
    t.json "extra_settings"
    t.decimal "cash_in_hand", precision: 10
    t.text "email_to"
    t.text "email_cc"
    t.text "email_bcc"
    t.json "custom_pagination"
    t.string "new_column_name"
    t.string "code"
    t.string "ds_prefix"
    t.json "voucher_prefixes"
    t.index ["account_id"], name: "index_pos_settings_on_account_id"
  end

  create_table "product_categories", id: :integer, charset: "utf8mb4", collation: "utf8mb4_unicode_ci", options: "ENGINE=InnoDB ROW_FORMAT=DYNAMIC", force: :cascade do |t|
    t.string "code"
    t.string "title"
    t.text "comment"
    t.datetime "created_at", precision: nil, null: false
    t.datetime "updated_at", precision: nil, null: false
    t.string "type"
    t.datetime "deleted_at", precision: nil
    t.integer "group"
    t.index ["deleted_at"], name: "index_product_categories_on_deleted_at"
  end

  create_table "product_groups", charset: "utf8mb4", collation: "utf8mb4_unicode_ci", force: :cascade do |t|
    t.string "code"
    t.string "title"
    t.text "comment"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.string "type"
    t.integer "group"
  end

  create_table "product_stock_exchanges", charset: "utf8mb4", collation: "utf8mb4_unicode_ci", options: "ENGINE=InnoDB ROW_FORMAT=DYNAMIC", force: :cascade do |t|
    t.bigint "product_id"
    t.integer "product_recipient_id"
    t.integer "quantity"
    t.datetime "created_at", precision: nil, null: false
    t.datetime "updated_at", precision: nil, null: false
    t.string "new_column_name"
    t.string "code"
    t.bigint "branch_id"
    t.index ["branch_id"], name: "index_product_stock_exchanges_on_branch_id"
    t.index ["product_id"], name: "index_product_stock_exchanges_on_product_id"
  end

  create_table "product_stock_logs", charset: "utf8mb4", collation: "utf8mb4_unicode_ci", force: :cascade do |t|
    t.string "stockable_type", null: false
    t.bigint "stockable_id", null: false
    t.float "quantity", null: false
    t.float "stock_before"
    t.float "stock_after"
    t.bigint "user_id"
    t.string "user_name"
    t.string "source_type"
    t.bigint "source_id"
    t.string "origin"
    t.string "origin_id"
    t.string "note"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.bigint "branch_id"
    t.index ["branch_id"], name: "index_product_stock_logs_on_branch_id"
    t.index ["created_at"], name: "index_product_stock_logs_on_created_at"
    t.index ["source_type", "source_id"], name: "index_product_stock_logs_on_source_type_and_source_id"
    t.index ["stockable_type", "stockable_id", "created_at"], name: "index_product_stock_logs_on_stockable_and_time"
    t.index ["user_id"], name: "index_product_stock_logs_on_user_id"
  end

  create_table "product_stocks", charset: "utf8mb4", collation: "utf8mb4_unicode_ci", options: "ENGINE=InnoDB ROW_FORMAT=DYNAMIC", force: :cascade do |t|
    t.bigint "product_id"
    t.decimal "in_stock", precision: 10
    t.decimal "out_stock", precision: 10
    t.decimal "stock", precision: 10
    t.decimal "cost_price", precision: 10
    t.decimal "sale_price", precision: 10
    t.datetime "created_at", precision: nil, null: false
    t.datetime "updated_at", precision: nil, null: false
    t.string "new_column_name"
    t.string "code"
    t.datetime "deleted_at", precision: nil
    t.index ["deleted_at"], name: "index_product_stocks_on_deleted_at"
    t.index ["product_id"], name: "index_product_stocks_on_product_id"
  end

  create_table "product_sub_categories", id: :integer, charset: "utf8mb4", collation: "utf8mb4_unicode_ci", options: "ENGINE=InnoDB ROW_FORMAT=DYNAMIC", force: :cascade do |t|
    t.integer "product_category_id"
    t.string "code"
    t.string "title"
    t.text "comment"
    t.datetime "created_at", precision: nil, null: false
    t.datetime "updated_at", precision: nil, null: false
    t.string "type"
    t.datetime "deleted_at", precision: nil
    t.integer "group"
    t.index ["deleted_at"], name: "index_product_sub_categories_on_deleted_at"
    t.index ["product_category_id"], name: "index_product_sub_categories_on_product_category_id"
  end

  create_table "product_warranties", charset: "utf8mb4", collation: "utf8mb4_unicode_ci", options: "ENGINE=InnoDB ROW_FORMAT=DYNAMIC", force: :cascade do |t|
    t.bigint "purchase_sale_detail_id"
    t.bigint "product_id"
    t.text "serial"
    t.datetime "created_at", precision: nil, null: false
    t.datetime "updated_at", precision: nil, null: false
    t.string "new_column_name"
    t.string "code"
    t.bigint "purchase_id"
    t.bigint "sale_id"
    t.bigint "sale_return_id"
    t.bigint "purchase_return_id"
    t.bigint "settlement_id"
    t.datetime "deleted_at"
    t.bigint "serial_adjustment_id"
    t.bigint "stock_transfer_id"
    t.index ["deleted_at"], name: "index_product_warranties_on_deleted_at"
    t.index ["product_id"], name: "index_product_warranties_on_product_id"
    t.index ["purchase_id"], name: "index_product_warranties_on_purchase_id"
    t.index ["purchase_return_id"], name: "index_product_warranties_on_purchase_return_id"
    t.index ["purchase_sale_detail_id"], name: "index_product_warranties_on_purchase_sale_detail_id"
    t.index ["sale_id"], name: "index_product_warranties_on_sale_id"
    t.index ["sale_return_id"], name: "index_product_warranties_on_sale_return_id"
    t.index ["serial_adjustment_id"], name: "index_product_warranties_on_serial_adjustment_id"
    t.index ["settlement_id"], name: "index_product_warranties_on_settlement_id"
    t.index ["stock_transfer_id"], name: "index_product_warranties_on_stock_transfer_id"
  end

  create_table "production_block_types", charset: "utf8mb4", collation: "utf8mb4_unicode_ci", options: "ENGINE=InnoDB ROW_FORMAT=DYNAMIC", force: :cascade do |t|
    t.string "title"
    t.integer "quantity"
    t.integer "status"
    t.text "comment"
    t.datetime "created_at", precision: nil, null: false
    t.datetime "updated_at", precision: nil, null: false
    t.string "new_column_name"
    t.string "code"
  end

  create_table "production_blocks", charset: "utf8mb4", collation: "utf8mb4_unicode_ci", options: "ENGINE=InnoDB ROW_FORMAT=DYNAMIC", force: :cascade do |t|
    t.bigint "production_block_type_id"
    t.string "title"
    t.integer "bricks_quantity"
    t.integer "tiles_quantity"
    t.datetime "date", precision: nil
    t.integer "status"
    t.text "comment"
    t.datetime "created_at", precision: nil, null: false
    t.datetime "updated_at", precision: nil, null: false
    t.bigint "production_cycle_id"
    t.integer "bhari_production_block_id"
    t.float "jalai_a"
    t.float "jalai_b"
    t.integer "production_status"
    t.bigint "purchase_sale_detail_id"
    t.float "jalai_a_quantity"
    t.float "jalai_b_quantity"
    t.string "new_column_name"
    t.string "code"
    t.index ["production_block_type_id"], name: "index_production_blocks_on_production_block_type_id"
    t.index ["production_cycle_id"], name: "index_production_blocks_on_production_cycle_id"
    t.index ["purchase_sale_detail_id"], name: "index_production_blocks_on_purchase_sale_detail_id"
  end

  create_table "production_cycles", charset: "utf8mb4", collation: "utf8mb4_unicode_ci", options: "ENGINE=InnoDB ROW_FORMAT=DYNAMIC", force: :cascade do |t|
    t.date "start_date"
    t.date "end_date"
    t.integer "status"
    t.text "comment"
    t.integer "cycle_type"
    t.datetime "created_at", precision: nil, null: false
    t.datetime "updated_at", precision: nil, null: false
    t.bigint "item_id"
    t.float "cost"
    t.float "quantity"
    t.float "total_cost"
    t.float "measurement_quantity"
    t.integer "lines"
    t.float "cost_per_line"
    t.float "per_product_cost"
    t.float "per_thousand_product_cost"
    t.float "item_quantity_per_line"
    t.float "total_item_quantity"
    t.float "per_ton_bricks"
    t.float "total_bricks"
    t.string "new_column_name"
    t.string "code"
    t.index ["item_id"], name: "index_production_cycles_on_item_id"
  end

  create_table "productions", id: :integer, charset: "utf8mb4", collation: "utf8mb4_unicode_ci", options: "ENGINE=InnoDB ROW_FORMAT=DYNAMIC", force: :cascade do |t|
    t.integer "product_id"
    t.decimal "operation_cost", precision: 10
    t.decimal "cost_price", precision: 10
    t.decimal "sale_price", precision: 10
    t.text "comment"
    t.integer "status"
    t.datetime "created_at", precision: nil, null: false
    t.datetime "updated_at", precision: nil, null: false
    t.string "new_column_name"
    t.string "code"
    t.index ["product_id"], name: "index_productions_on_product_id"
  end

  create_table "products", id: :integer, charset: "utf8mb4", collation: "utf8mb4_unicode_ci", options: "ENGINE=InnoDB ROW_FORMAT=DYNAMIC", force: :cascade do |t|
    t.integer "item_type_id"
    t.string "code"
    t.string "title"
    t.integer "product_category_id"
    t.integer "product_sub_category_id"
    t.integer "acquire_type"
    t.integer "purchase_type"
    t.integer "purchase_unit"
    t.integer "purchase_factor"
    t.float "cost"
    t.float "sale"
    t.float "minimum"
    t.float "optimal"
    t.float "maximum"
    t.integer "currency"
    t.text "comment"
    t.datetime "created_at", precision: nil, null: false
    t.datetime "updated_at", precision: nil, null: false
    t.float "stock", default: 0.0
    t.string "location"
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
    t.integer "product_type", default: 0
    t.float "measurement_quantity"
    t.bigint "raw_product_id"
    t.float "gst", default: 0.0
    t.float "vat", default: 0.0
    t.float "hst", default: 0.0
    t.float "pst", default: 0.0
    t.float "qst", default: 0.0
    t.boolean "with_serial"
    t.text "warranty_list"
    t.float "marla"
    t.float "square_feet"
    t.integer "quantity_type"
    t.integer "weight_type"
    t.string "guid"
    t.boolean "persqrft", default: false
    t.integer "plot_status"
    t.bigint "product_group_id"
    t.datetime "deleted_at", precision: nil
    t.float "buffer_qty", default: 0.0
    t.integer "warranty_months"
    t.index ["deleted_at"], name: "index_products_on_deleted_at"
    t.index ["item_type_id"], name: "index_products_on_item_type_id"
    t.index ["product_category_id"], name: "index_products_on_product_category_id"
    t.index ["product_group_id"], name: "index_products_on_product_group_id"
    t.index ["product_sub_category_id"], name: "index_products_on_product_sub_category_id"
    t.index ["raw_product_id"], name: "index_products_on_raw_product_id"
  end

  create_table "profit_reports", charset: "utf8mb4", collation: "utf8mb4_unicode_ci", force: :cascade do |t|
    t.datetime "sale_from", precision: nil
    t.datetime "sale_to", precision: nil
    t.datetime "purchase_from", precision: nil
    t.datetime "purchase_to", precision: nil
    t.datetime "expense_from", precision: nil
    t.datetime "expense_to", precision: nil
    t.datetime "investment_from", precision: nil
    t.datetime "investment_to", precision: nil
    t.datetime "loan_from", precision: nil
    t.datetime "loan_to", precision: nil
    t.decimal "total_sale", precision: 18, scale: 2
    t.decimal "total_purchase", precision: 18, scale: 2
    t.decimal "total_expense", precision: 18, scale: 2
    t.float "total_loan_credit"
    t.float "total_loan_debit"
    t.float "total_investment_credit"
    t.float "total_investment_debit"
    t.decimal "miscellaneous_amount", precision: 18, scale: 2
    t.text "comment"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.string "new_column_name"
    t.string "code"
    t.datetime "salary_from", precision: nil
    t.datetime "salary_to", precision: nil
    t.decimal "total_salary", precision: 18, scale: 2
    t.datetime "deleted_at", precision: nil
    t.decimal "total_cogs", precision: 18, scale: 2
    t.decimal "stock_value", precision: 18, scale: 2
    t.decimal "sale_quantity", precision: 18, scale: 3
    t.decimal "purchase_quantity", precision: 18, scale: 3
    t.decimal "stock_quantity", precision: 18, scale: 3
    t.boolean "materials_consumed", default: false, null: false
    t.index ["deleted_at"], name: "index_profit_reports_on_deleted_at"
  end

  create_table "project_expenses", charset: "utf8mb4", collation: "utf8mb4_unicode_ci", force: :cascade do |t|
    t.bigint "project_id"
    t.float "amount"
    t.string "project_expense_type"
    t.text "comment"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.string "new_column_name"
    t.string "code"
    t.index ["project_id"], name: "index_project_expenses_on_project_id"
  end

  create_table "project_investments", charset: "utf8mb4", collation: "utf8mb4_unicode_ci", force: :cascade do |t|
    t.bigint "sys_user_id"
    t.bigint "project_id"
    t.float "amount"
    t.text "comment"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.string "new_column_name"
    t.string "code"
    t.index ["project_id"], name: "index_project_investments_on_project_id"
    t.index ["sys_user_id"], name: "index_project_investments_on_sys_user_id"
  end

  create_table "projects", charset: "utf8mb4", collation: "utf8mb4_unicode_ci", force: :cascade do |t|
    t.string "name"
    t.text "comment"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.string "new_column_name"
    t.string "code"
  end

  create_table "property_installments", charset: "utf8mb4", collation: "utf8mb4_unicode_ci", options: "ENGINE=InnoDB ROW_FORMAT=DYNAMIC", force: :cascade do |t|
    t.bigint "property_plan_id"
    t.integer "installment_no"
    t.decimal "installment_price", precision: 15, scale: 2
    t.datetime "created_at", precision: nil, null: false
    t.datetime "updated_at", precision: nil, null: false
    t.datetime "due_date", precision: nil
    t.integer "due_status"
    t.float "high_price"
    t.float "normal_price"
    t.text "bank_detail"
    t.integer "payment_method"
    t.text "payment_detail"
    t.string "installment_type"
    t.text "comment"
    t.string "new_column_name"
    t.string "code"
    t.decimal "paid_amount", precision: 15, scale: 2, default: "0.0"
    t.decimal "remaining_amount", precision: 15, scale: 2, default: "0.0"
    t.index ["property_plan_id"], name: "index_property_installments_on_property_plan_id"
  end

  create_table "property_plans", charset: "utf8mb4", collation: "utf8mb4_unicode_ci", options: "ENGINE=InnoDB ROW_FORMAT=DYNAMIC", force: :cascade do |t|
    t.integer "property_type"
    t.decimal "area_in_marla", precision: 7, scale: 2
    t.decimal "price_per_marla", precision: 15, scale: 2
    t.decimal "total_price", precision: 15, scale: 2
    t.integer "payment_type"
    t.integer "payment_plan"
    t.integer "no_of_installments"
    t.decimal "advance", precision: 15, scale: 2
    t.integer "high_amount_installments"
    t.decimal "total_high_amount", precision: 15, scale: 2
    t.datetime "created_at", precision: nil, null: false
    t.datetime "updated_at", precision: nil, null: false
    t.bigint "order_id"
    t.decimal "last_instalment", precision: 15, scale: 5, default: "0.0"
    t.datetime "due_date", precision: nil
    t.integer "due_status"
    t.text "bank_detail"
    t.integer "payment_method"
    t.text "payment_detail"
    t.float "booking", default: 0.0
    t.float "digging", default: 0.0
    t.float "grey", default: 0.0
    t.float "possession", default: 0.0
    t.float "installment", default: 0.0
    t.float "six_month_installment", default: 0.0
    t.float "balloon_payment", default: 0.0
    t.string "new_column_name"
    t.string "code"
    t.bigint "sale_order_id"
    t.bigint "purchase_order_id"
    t.index ["order_id"], name: "index_property_plans_on_order_id"
    t.index ["purchase_order_id"], name: "index_property_plans_on_purchase_order_id"
    t.index ["sale_order_id"], name: "index_property_plans_on_sale_order_id"
  end

  create_table "purchase_items", id: :integer, charset: "utf8mb4", collation: "utf8mb4_unicode_ci", options: "ENGINE=InnoDB ROW_FORMAT=DYNAMIC", force: :cascade do |t|
    t.bigint "purchase_id"
    t.integer "item_id"
    t.float "quantity"
    t.float "cost_price"
    t.float "sale_price"
    t.float "total_cost_price"
    t.float "total_sale_price"
    t.integer "status"
    t.text "comment"
    t.datetime "created_at", precision: nil, null: false
    t.datetime "updated_at", precision: nil, null: false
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
    t.datetime "expiry_date", precision: nil
    t.float "remaining_quantity"
    t.float "extra_expence"
    t.float "extra_quantity"
    t.decimal "gst", precision: 15, scale: 2
    t.decimal "gst_amount", precision: 15, scale: 2
    t.datetime "inward_date", precision: nil
    t.datetime "closed_date", precision: nil
    t.float "panelty_pandri"
    t.float "rent_pandri"
    t.float "total_pandri_bill"
    t.float "marla"
    t.float "square_feet"
    t.float "thakadar_mazdoori"
    t.bigint "legacy_psi_id"
    t.datetime "deleted_at", precision: nil
    t.float "balance_qty"
    t.bigint "branch_id"
    t.index ["branch_id"], name: "index_purchase_items_on_branch_id"
    t.index ["deleted_at"], name: "index_purchase_items_on_deleted_at"
    t.index ["item_id"], name: "index_purchase_items_on_item_id"
    t.index ["kind"], name: "index_purchase_items_on_kind"
    t.index ["legacy_psi_id"], name: "index_purchase_items_on_legacy_psi_id"
    t.index ["product_id"], name: "index_purchase_items_on_product_id"
    t.index ["purchase_id"], name: "index_purchase_items_on_purchase_id"
  end

  create_table "purchase_order_items", charset: "utf8mb4", collation: "utf8mb4_unicode_ci", force: :cascade do |t|
    t.bigint "purchase_order_id"
    t.bigint "product_id"
    t.bigint "item_id"
    t.float "quantity"
    t.float "cost_price"
    t.float "sale_price"
    t.float "total_cost_price"
    t.float "total_sale_price"
    t.integer "status"
    t.text "comment"
    t.integer "transaction_type"
    t.float "discount_price"
    t.integer "purchase_sale_type"
    t.datetime "expiry_date", precision: nil
    t.datetime "created_at", precision: nil, null: false
    t.datetime "updated_at", precision: nil, null: false
    t.float "marla"
    t.float "square_feet"
    t.decimal "gst", precision: 15, scale: 2
    t.decimal "gst_amount", precision: 15, scale: 2
    t.float "extra_expence"
    t.string "marka"
    t.string "vehicle_no"
    t.string "builty_no"
    t.string "challan_no"
    t.string "code"
    t.date "inward_date"
    t.bigint "legacy_order_item_id"
    t.index ["item_id"], name: "index_purchase_order_items_on_item_id"
    t.index ["legacy_order_item_id"], name: "index_purchase_order_items_on_legacy_order_item_id"
    t.index ["product_id"], name: "index_purchase_order_items_on_product_id"
    t.index ["purchase_order_id"], name: "index_purchase_order_items_on_purchase_order_id"
  end

  create_table "purchase_orders", charset: "utf8mb4", collation: "utf8mb4_unicode_ci", force: :cascade do |t|
    t.bigint "sys_user_id"
    t.integer "transaction_type"
    t.float "total_bill"
    t.float "amount"
    t.float "discount_price"
    t.integer "status"
    t.text "comment"
    t.integer "voucher_id"
    t.bigint "account_id"
    t.float "carriage"
    t.float "loading"
    t.datetime "created_at", precision: nil, null: false
    t.datetime "updated_at", precision: nil, null: false
    t.integer "with_gst"
    t.text "bank_detail"
    t.integer "payment_method"
    t.text "payment_detail"
    t.string "guid"
    t.text "external_comments"
    t.string "form_no"
    t.string "code"
    t.datetime "deleted_at", precision: nil
    t.bigint "legacy_order_id"
    t.bigint "branch_id"
    t.index ["account_id"], name: "index_purchase_orders_on_account_id"
    t.index ["branch_id"], name: "index_purchase_orders_on_branch_id"
    t.index ["code"], name: "index_purchase_orders_on_code"
    t.index ["deleted_at"], name: "index_purchase_orders_on_deleted_at"
    t.index ["guid"], name: "index_purchase_orders_on_guid"
    t.index ["legacy_order_id"], name: "index_purchase_orders_on_legacy_order_id"
    t.index ["sys_user_id"], name: "index_purchase_orders_on_sys_user_id"
  end

  create_table "purchase_return_items", id: :integer, charset: "utf8mb4", collation: "utf8mb4_unicode_ci", options: "ENGINE=InnoDB ROW_FORMAT=DYNAMIC", force: :cascade do |t|
    t.bigint "purchase_return_id"
    t.integer "item_id"
    t.float "quantity"
    t.float "cost_price"
    t.float "sale_price"
    t.float "total_cost_price"
    t.float "total_sale_price"
    t.integer "status"
    t.text "comment"
    t.datetime "created_at", precision: nil, null: false
    t.datetime "updated_at", precision: nil, null: false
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
    t.datetime "expiry_date", precision: nil
    t.float "remaining_quantity"
    t.float "extra_expence"
    t.float "extra_quantity"
    t.decimal "gst", precision: 15, scale: 2
    t.decimal "gst_amount", precision: 15, scale: 2
    t.datetime "inward_date", precision: nil
    t.datetime "closed_date", precision: nil
    t.float "panelty_pandri"
    t.float "rent_pandri"
    t.float "total_pandri_bill"
    t.float "marla"
    t.float "square_feet"
    t.float "thakadar_mazdoori"
    t.bigint "legacy_psi_id"
    t.datetime "deleted_at", precision: nil
    t.bigint "branch_id"
    t.index ["branch_id"], name: "index_purchase_return_items_on_branch_id"
    t.index ["deleted_at"], name: "index_purchase_return_items_on_deleted_at"
    t.index ["item_id"], name: "index_purchase_return_items_on_item_id"
    t.index ["kind"], name: "index_purchase_return_items_on_kind"
    t.index ["legacy_psi_id"], name: "index_purchase_return_items_on_legacy_psi_id"
    t.index ["product_id"], name: "index_purchase_return_items_on_product_id"
    t.index ["purchase_return_id"], name: "index_purchase_return_items_on_purchase_return_id"
  end

  create_table "purchase_returns", id: :integer, charset: "utf8mb4", collation: "utf8mb4_unicode_ci", options: "ENGINE=InnoDB ROW_FORMAT=DYNAMIC", force: :cascade do |t|
    t.integer "sys_user_id"
    t.integer "kind"
    t.float "total_bill"
    t.float "amount"
    t.float "discount_price"
    t.integer "status"
    t.text "comment"
    t.datetime "created_at", precision: nil, null: false
    t.datetime "updated_at", precision: nil, null: false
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
    t.datetime "g_d_date", precision: nil
    t.string "quantity"
    t.string "dispatched_to"
    t.datetime "despatch_date", precision: nil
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
    t.datetime "start_date", precision: nil
    t.datetime "end_date", precision: nil
    t.string "makkah_hotel"
    t.string "madinah_hotel"
    t.datetime "deleted_at", precision: nil
    t.bigint "legacy_psd_id"
    t.bigint "branch_id"
    t.string "code"
    t.index ["account_id"], name: "index_purchase_returns_on_account_id"
    t.index ["branch_id"], name: "index_purchase_returns_on_branch_id"
    t.index ["code"], name: "index_purchase_returns_on_code"
    t.index ["deleted_at"], name: "index_purchase_returns_on_deleted_at"
    t.index ["kind"], name: "index_purchase_returns_on_kind"
    t.index ["legacy_psd_id"], name: "index_purchase_returns_on_legacy_psd_id"
    t.index ["order_id"], name: "index_purchase_returns_on_order_id"
    t.index ["purchase_id"], name: "index_purchase_returns_on_purchase_id"
    t.index ["staff_id"], name: "index_purchase_returns_on_staff_id"
    t.index ["sys_user_id"], name: "index_purchase_returns_on_sys_user_id"
  end

  create_table "purchase_sale_details", id: :integer, charset: "utf8mb4", collation: "utf8mb4_unicode_ci", options: "ENGINE=InnoDB ROW_FORMAT=DYNAMIC", force: :cascade do |t|
    t.integer "sys_user_id"
    t.integer "transaction_type"
    t.float "total_bill"
    t.float "amount"
    t.float "discount_price"
    t.integer "status"
    t.text "comment"
    t.datetime "created_at", precision: nil, null: false
    t.datetime "updated_at", precision: nil, null: false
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
    t.datetime "g_d_date", precision: nil
    t.string "quantity"
    t.string "dispatched_to"
    t.datetime "despatch_date", precision: nil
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
    t.datetime "start_date", precision: nil
    t.datetime "end_date", precision: nil
    t.string "makkah_hotel"
    t.string "madinah_hotel"
    t.string "booking_source"
    t.index ["account_id"], name: "index_purchase_sale_details_on_account_id"
    t.index ["created_at"], name: "idx_purchase_sale_details_created_at"
    t.index ["order_id"], name: "index_purchase_sale_details_on_order_id"
    t.index ["staff_id"], name: "index_purchase_sale_details_on_staff_id"
    t.index ["sys_user_id"], name: "index_purchase_sale_details_on_sys_user_id"
    t.index ["updated_at"], name: "idx_purchase_sale_details_updated_at"
  end

  create_table "purchase_sale_hotel_details", id: :integer, charset: "utf8mb4", collation: "utf8mb4_unicode_ci", force: :cascade do |t|
    t.integer "purchase_sale_detail_id", null: false
    t.string "city", default: "makkah", null: false
    t.text "details"
    t.integer "position", default: 0, null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["purchase_sale_detail_id"], name: "index_purchase_sale_hotel_details_on_purchase_sale_detail_id"
  end

  create_table "purchase_sale_items", id: :integer, charset: "utf8mb4", collation: "utf8mb4_unicode_ci", options: "ENGINE=InnoDB ROW_FORMAT=DYNAMIC", force: :cascade do |t|
    t.integer "purchase_sale_detail_id"
    t.integer "item_id"
    t.float "quantity"
    t.float "cost_price"
    t.float "sale_price"
    t.float "total_cost_price"
    t.float "total_sale_price"
    t.integer "status"
    t.text "comment"
    t.datetime "created_at", precision: nil, null: false
    t.datetime "updated_at", precision: nil, null: false
    t.integer "product_id"
    t.integer "transaction_type"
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
    t.datetime "expiry_date", precision: nil
    t.float "remaining_quantity"
    t.float "extra_expence"
    t.float "extra_quantity"
    t.decimal "gst", precision: 15, scale: 2
    t.decimal "gst_amount", precision: 15, scale: 2
    t.datetime "inward_date", precision: nil
    t.datetime "closed_date", precision: nil
    t.float "panelty_pandri"
    t.float "rent_pandri"
    t.float "total_pandri_bill"
    t.float "marla"
    t.float "square_feet"
    t.float "thakadar_mazdoori"
    t.float "balance_qty"
    t.index ["created_at"], name: "idx_purchase_sale_items_created_at"
    t.index ["item_id"], name: "index_purchase_sale_items_on_item_id"
    t.index ["product_id"], name: "index_purchase_sale_items_on_product_id"
    t.index ["purchase_sale_detail_id"], name: "index_purchase_sale_items_on_purchase_sale_detail_id"
  end

  create_table "purchases", id: :integer, charset: "utf8mb4", collation: "utf8mb4_unicode_ci", options: "ENGINE=InnoDB ROW_FORMAT=DYNAMIC", force: :cascade do |t|
    t.integer "sys_user_id"
    t.integer "kind"
    t.float "total_bill"
    t.float "amount"
    t.float "discount_price"
    t.integer "status"
    t.text "comment"
    t.datetime "created_at", precision: nil, null: false
    t.datetime "updated_at", precision: nil, null: false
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
    t.datetime "g_d_date", precision: nil
    t.string "quantity"
    t.string "dispatched_to"
    t.datetime "despatch_date", precision: nil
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
    t.datetime "start_date", precision: nil
    t.datetime "end_date", precision: nil
    t.string "makkah_hotel"
    t.string "madinah_hotel"
    t.datetime "deleted_at", precision: nil
    t.bigint "legacy_psd_id"
    t.bigint "branch_id"
    t.string "code"
    t.index ["account_id"], name: "index_purchases_on_account_id"
    t.index ["branch_id"], name: "index_purchases_on_branch_id"
    t.index ["code"], name: "index_purchases_on_code"
    t.index ["deleted_at"], name: "index_purchases_on_deleted_at"
    t.index ["kind"], name: "index_purchases_on_kind"
    t.index ["legacy_psd_id"], name: "index_purchases_on_legacy_psd_id"
    t.index ["order_id"], name: "index_purchases_on_order_id"
    t.index ["staff_id"], name: "index_purchases_on_staff_id"
    t.index ["sys_user_id"], name: "index_purchases_on_sys_user_id"
  end

  create_table "push_subscriptions", charset: "utf8mb4", collation: "utf8mb4_unicode_ci", force: :cascade do |t|
    t.integer "user_id", null: false
    t.text "endpoint", null: false
    t.string "endpoint_digest", limit: 64, null: false
    t.string "p256dh", null: false
    t.string "auth", null: false
    t.string "user_agent", limit: 512
    t.datetime "last_sent_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["endpoint_digest"], name: "index_push_subscriptions_on_endpoint_digest", unique: true
    t.index ["user_id"], name: "index_push_subscriptions_on_user_id"
  end

  create_table "qr_login_tickets", charset: "utf8mb4", collation: "utf8mb4_unicode_ci", force: :cascade do |t|
    t.string "kind", limit: 8, null: false
    t.string "status", limit: 12, default: "pending", null: false
    t.string "token_digest", limit: 64, null: false
    t.string "secret_digest", limit: 64
    t.string "short_code", limit: 8
    t.integer "user_id"
    t.datetime "expires_at", null: false
    t.string "requester_ip", limit: 64
    t.string "requester_user_agent", limit: 512
    t.string "requester_location"
    t.string "approver_ip", limit: 64
    t.string "approver_user_agent", limit: 512
    t.string "claimer_ip", limit: 64
    t.string "claimer_user_agent", limit: 512
    t.datetime "approved_at"
    t.datetime "denied_at"
    t.datetime "used_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["short_code"], name: "index_qr_login_tickets_on_short_code", unique: true
    t.index ["status", "expires_at"], name: "index_qr_login_tickets_on_status_and_expires_at"
    t.index ["token_digest"], name: "index_qr_login_tickets_on_token_digest", unique: true
    t.index ["user_id"], name: "index_qr_login_tickets_on_user_id"
  end

  create_table "raw_products", charset: "utf8mb4", collation: "utf8mb4_unicode_ci", options: "ENGINE=InnoDB ROW_FORMAT=DYNAMIC", force: :cascade do |t|
    t.string "code"
    t.string "title"
    t.float "stock"
    t.integer "acquire_type"
    t.float "cost"
    t.float "sale"
    t.float "minimum"
    t.float "optimal"
    t.float "maximum"
    t.datetime "created_at", precision: nil, null: false
    t.datetime "updated_at", precision: nil, null: false
    t.integer "first_stock", default: 0
    t.integer "second_stock", default: 0
    t.integer "third_stock", default: 0
    t.integer "nakasi_stock", default: 0
  end

  create_table "remarks", charset: "utf8mb4", collation: "utf8mb4_unicode_ci", force: :cascade do |t|
    t.integer "user"
    t.text "body"
    t.text "message"
    t.text "comment"
    t.string "remark_type"
    t.string "remarkable_type", null: false
    t.bigint "remarkable_id", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.string "from_cnic"
    t.string "from_phone"
    t.float "transfer_fee"
    t.json "extra_data"
    t.index ["remarkable_type", "remarkable_id"], name: "index_remarks_on_remarkable"
  end

  create_table "reports", charset: "utf8mb4", collation: "utf8mb4_unicode_ci", force: :cascade do |t|
    t.string "title"
    t.string "description"
    t.string "link"
    t.string "report_model"
    t.json "extra_json"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.datetime "deleted_at", precision: nil
    t.string "code"
    t.index ["deleted_at"], name: "index_reports_on_deleted_at"
  end

  create_table "restaurant_dining_areas", charset: "utf8mb4", collation: "utf8mb4_unicode_ci", force: :cascade do |t|
    t.string "name", null: false
    t.integer "service_charge_type", default: 0, null: false
    t.decimal "service_charge_value", precision: 15, scale: 2, default: "0.0", null: false
    t.integer "sort_order", default: 0, null: false
    t.boolean "active", default: true, null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
  end

  create_table "restaurant_kitchen_tickets", charset: "utf8mb4", collation: "utf8mb4_unicode_ci", force: :cascade do |t|
    t.bigint "order_id", null: false
    t.integer "number", null: false
    t.datetime "printed_at"
    t.integer "printed_by_id"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["order_id", "number"], name: "index_restaurant_kitchen_tickets_on_order_id_and_number", unique: true
    t.index ["order_id"], name: "index_restaurant_kitchen_tickets_on_order_id"
  end

  create_table "restaurant_openings", charset: "utf8mb4", collation: "utf8mb4_unicode_ci", force: :cascade do |t|
    t.date "business_date", null: false
    t.datetime "opened_at", null: false
    t.datetime "closed_at"
    t.integer "opened_by_id"
    t.integer "closed_by_id"
    t.boolean "auto_opened", default: false, null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.virtual "open_flag", type: :integer, as: "(case when (`closed_at` is null) then 1 end)", stored: true
    t.index ["business_date"], name: "index_restaurant_openings_on_business_date"
    t.index ["open_flag"], name: "index_restaurant_openings_on_open_flag", unique: true
  end

  create_table "restaurant_order_items", charset: "utf8mb4", collation: "utf8mb4_unicode_ci", force: :cascade do |t|
    t.bigint "order_id", null: false
    t.integer "product_id", null: false
    t.decimal "quantity", precision: 15, scale: 3, null: false
    t.decimal "unit_price", precision: 15, scale: 2, default: "0.0", null: false
    t.string "note"
    t.integer "kitchen_status", default: 0, null: false
    t.bigint "kitchen_ticket_id"
    t.string "void_reason"
    t.integer "voided_by_id"
    t.datetime "voided_at"
    t.integer "added_by_id"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["kitchen_status"], name: "index_restaurant_order_items_on_kitchen_status"
    t.index ["kitchen_ticket_id"], name: "index_restaurant_order_items_on_kitchen_ticket_id"
    t.index ["order_id"], name: "index_restaurant_order_items_on_order_id"
    t.index ["product_id"], name: "index_restaurant_order_items_on_product_id"
  end

  create_table "restaurant_orders", charset: "utf8mb4", collation: "utf8mb4_unicode_ci", force: :cascade do |t|
    t.bigint "table_id"
    t.integer "order_type", default: 0, null: false
    t.integer "status", default: 0, null: false
    t.integer "sys_user_id"
    t.bigint "staff_id"
    t.date "business_date", null: false
    t.integer "daily_number", null: false
    t.integer "service_charge_type", default: 0, null: false
    t.decimal "service_charge_value", precision: 15, scale: 2, default: "0.0", null: false
    t.integer "discount_type", default: 0, null: false
    t.decimal "discount_value", precision: 15, scale: 2, default: "0.0", null: false
    t.text "notes"
    t.datetime "opened_at", null: false
    t.datetime "closed_at"
    t.bigint "sale_id"
    t.bigint "merged_into_id"
    t.string "cancel_reason"
    t.integer "opened_by_id"
    t.integer "closed_by_id"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.virtual "open_table_id", type: :bigint, as: "(case when (`status` = 0) then `table_id` end)", stored: true
    t.string "delivery_phone", limit: 30
    t.text "delivery_address"
    t.bigint "opening_id"
    t.index ["business_date", "daily_number"], name: "index_restaurant_orders_on_business_date_and_daily_number", unique: true
    t.index ["open_table_id"], name: "index_restaurant_orders_on_open_table_id", unique: true
    t.index ["opening_id"], name: "index_restaurant_orders_on_opening_id"
    t.index ["sale_id"], name: "index_restaurant_orders_on_sale_id"
    t.index ["staff_id"], name: "index_restaurant_orders_on_staff_id"
    t.index ["status"], name: "index_restaurant_orders_on_status"
    t.index ["sys_user_id"], name: "index_restaurant_orders_on_sys_user_id"
    t.index ["table_id"], name: "index_restaurant_orders_on_table_id"
  end

  create_table "restaurant_tables", charset: "utf8mb4", collation: "utf8mb4_unicode_ci", force: :cascade do |t|
    t.bigint "dining_area_id", null: false
    t.string "name", null: false
    t.integer "seats"
    t.integer "discount_type", default: 0, null: false
    t.decimal "discount_value", precision: 15, scale: 2, default: "0.0", null: false
    t.integer "sort_order", default: 0, null: false
    t.boolean "active", default: true, null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["dining_area_id"], name: "index_restaurant_tables_on_dining_area_id"
  end

  create_table "salaries", id: :integer, charset: "utf8mb4", collation: "utf8mb4_unicode_ci", options: "ENGINE=InnoDB ROW_FORMAT=DYNAMIC", force: :cascade do |t|
    t.integer "paid_salary"
    t.integer "advance", default: 0
    t.integer "leaves_in_month", default: 0
    t.integer "staff_id"
    t.integer "paid_to"
    t.integer "payment_type"
    t.integer "advance_amount", default: 0
    t.integer "advance_due_till_this_transaction", default: 0
    t.datetime "created_at", precision: nil, null: false
    t.datetime "updated_at", precision: nil, null: false
    t.integer "account_id"
    t.text "comment"
    t.float "balance"
    t.float "total_balance"
    t.index ["account_id"], name: "index_salaries_on_account_id"
    t.index ["created_at"], name: "idx_salaries_created_at"
    t.index ["staff_id"], name: "index_salaries_on_staff_id"
  end

  create_table "salary_detail_product_quantities", charset: "utf8mb4", collation: "utf8mb4_unicode_ci", options: "ENGINE=InnoDB ROW_FORMAT=DYNAMIC", force: :cascade do |t|
    t.bigint "salary_detail_id"
    t.bigint "staff_id"
    t.bigint "product_id"
    t.float "quantity"
    t.datetime "created_at", precision: nil, null: false
    t.datetime "updated_at", precision: nil, null: false
    t.index ["product_id"], name: "index_salary_detail_product_quantities_on_product_id"
    t.index ["salary_detail_id"], name: "index_salary_detail_product_quantities_on_salary_detail_id"
    t.index ["staff_id"], name: "index_salary_detail_product_quantities_on_staff_id"
  end

  create_table "salary_details", id: :integer, charset: "utf8mb4", collation: "utf8mb4_unicode_ci", options: "ENGINE=InnoDB ROW_FORMAT=DYNAMIC", force: :cascade do |t|
    t.integer "staff_id"
    t.float "wage_rate"
    t.float "quantity"
    t.float "amount"
    t.text "remarks"
    t.text "comment"
    t.datetime "created_at", precision: nil, null: false
    t.datetime "updated_at", precision: nil, null: false
    t.integer "product_id"
    t.integer "status"
    t.integer "extra"
    t.bigint "daily_book_id"
    t.bigint "raw_product_id"
    t.float "raw_quantity"
    t.float "raw_wage_rate"
    t.float "gift_rate"
    t.float "coverge_rate"
    t.float "wage_debit"
    t.float "gift_pay"
    t.float "coverge_pay"
    t.integer "staff_pathera_id"
    t.integer "transaction_location"
    t.integer "khakar_quanity"
    t.integer "khakar_remaning"
    t.integer "khakar_debit"
    t.integer "khakar_wast"
    t.integer "khakar_extra"
    t.integer "khakar_credit"
    t.integer "pather_remaning_quanity"
    t.integer "pather_salary_detail_id"
    t.bigint "purchase_sale_detail_id"
    t.integer "pather_khakar_wast"
    t.float "balance"
    t.float "total_balance"
    t.float "cement"
    t.bigint "purchase_id"
    t.bigint "sale_id"
    t.bigint "sale_return_id"
    t.bigint "purchase_return_id"
    t.bigint "cold_storage_inward_id"
    t.bigint "cold_storage_outward_id"
    t.bigint "cold_storage_rack_transfer_id"
    t.bigint "settlement_id"
    t.index ["cold_storage_inward_id"], name: "index_salary_details_on_cold_storage_inward_id"
    t.index ["cold_storage_outward_id"], name: "index_salary_details_on_cold_storage_outward_id"
    t.index ["cold_storage_rack_transfer_id"], name: "index_salary_details_on_cold_storage_rack_transfer_id"
    t.index ["daily_book_id"], name: "index_salary_details_on_daily_book_id"
    t.index ["product_id"], name: "index_salary_details_on_product_id"
    t.index ["purchase_id"], name: "index_salary_details_on_purchase_id"
    t.index ["purchase_return_id"], name: "index_salary_details_on_purchase_return_id"
    t.index ["purchase_sale_detail_id"], name: "index_salary_details_on_purchase_sale_detail_id"
    t.index ["raw_product_id"], name: "index_salary_details_on_raw_product_id"
    t.index ["sale_id"], name: "index_salary_details_on_sale_id"
    t.index ["sale_return_id"], name: "index_salary_details_on_sale_return_id"
    t.index ["settlement_id"], name: "index_salary_details_on_settlement_id"
    t.index ["staff_id"], name: "index_salary_details_on_staff_id"
  end

  create_table "sale_closes", charset: "utf8mb4", collation: "utf8mb4_unicode_ci", force: :cascade do |t|
    t.string "title"
    t.decimal "credit", precision: 10
    t.decimal "debit", precision: 10
    t.decimal "balance", precision: 10
    t.text "comment"
    t.bigint "account_id"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.datetime "data_from", precision: nil
    t.datetime "data_to", precision: nil
    t.string "data_type"
    t.index ["account_id"], name: "index_sale_closes_on_account_id"
  end

  create_table "sale_items", id: :integer, charset: "utf8mb4", collation: "utf8mb4_unicode_ci", options: "ENGINE=InnoDB ROW_FORMAT=DYNAMIC", force: :cascade do |t|
    t.bigint "sale_id"
    t.integer "item_id"
    t.float "quantity"
    t.float "cost_price"
    t.float "sale_price"
    t.float "total_cost_price"
    t.float "total_sale_price"
    t.integer "status"
    t.text "comment"
    t.datetime "created_at", precision: nil, null: false
    t.datetime "updated_at", precision: nil, null: false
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
    t.datetime "expiry_date", precision: nil
    t.float "remaining_quantity"
    t.float "extra_expence"
    t.float "extra_quantity"
    t.decimal "gst", precision: 15, scale: 2
    t.decimal "gst_amount", precision: 15, scale: 2
    t.datetime "inward_date", precision: nil
    t.datetime "closed_date", precision: nil
    t.float "panelty_pandri"
    t.float "rent_pandri"
    t.float "total_pandri_bill"
    t.float "marla"
    t.float "square_feet"
    t.float "thakadar_mazdoori"
    t.bigint "legacy_psi_id"
    t.datetime "deleted_at", precision: nil
    t.bigint "branch_id"
    t.index ["branch_id"], name: "index_sale_items_on_branch_id"
    t.index ["deleted_at"], name: "index_sale_items_on_deleted_at"
    t.index ["item_id"], name: "index_sale_items_on_item_id"
    t.index ["kind"], name: "index_sale_items_on_kind"
    t.index ["legacy_psi_id"], name: "index_sale_items_on_legacy_psi_id"
    t.index ["product_id"], name: "index_sale_items_on_product_id"
    t.index ["sale_id"], name: "index_sale_items_on_sale_id"
  end

  create_table "sale_order_items", charset: "utf8mb4", collation: "utf8mb4_unicode_ci", force: :cascade do |t|
    t.bigint "sale_order_id"
    t.bigint "product_id"
    t.bigint "item_id"
    t.float "quantity"
    t.float "cost_price"
    t.float "sale_price"
    t.float "total_cost_price"
    t.float "total_sale_price"
    t.integer "status"
    t.text "comment"
    t.integer "transaction_type"
    t.float "discount_price"
    t.integer "purchase_sale_type"
    t.datetime "expiry_date", precision: nil
    t.datetime "created_at", precision: nil, null: false
    t.datetime "updated_at", precision: nil, null: false
    t.float "marla"
    t.float "square_feet"
    t.decimal "gst", precision: 15, scale: 2
    t.decimal "gst_amount", precision: 15, scale: 2
    t.float "extra_expence"
    t.string "marka"
    t.string "vehicle_no"
    t.string "builty_no"
    t.string "challan_no"
    t.string "code"
    t.date "inward_date"
    t.bigint "legacy_order_item_id"
    t.index ["item_id"], name: "index_sale_order_items_on_item_id"
    t.index ["legacy_order_item_id"], name: "index_sale_order_items_on_legacy_order_item_id"
    t.index ["product_id"], name: "index_sale_order_items_on_product_id"
    t.index ["sale_order_id"], name: "index_sale_order_items_on_sale_order_id"
  end

  create_table "sale_orders", charset: "utf8mb4", collation: "utf8mb4_unicode_ci", force: :cascade do |t|
    t.bigint "sys_user_id"
    t.integer "transaction_type"
    t.float "total_bill"
    t.float "amount"
    t.float "discount_price"
    t.integer "status"
    t.text "comment"
    t.integer "voucher_id"
    t.bigint "account_id"
    t.float "carriage"
    t.float "loading"
    t.datetime "created_at", precision: nil, null: false
    t.datetime "updated_at", precision: nil, null: false
    t.integer "with_gst"
    t.text "bank_detail"
    t.integer "payment_method"
    t.text "payment_detail"
    t.string "guid"
    t.text "external_comments"
    t.string "form_no"
    t.string "code"
    t.datetime "deleted_at", precision: nil
    t.bigint "legacy_order_id"
    t.bigint "branch_id"
    t.index ["account_id"], name: "index_sale_orders_on_account_id"
    t.index ["branch_id"], name: "index_sale_orders_on_branch_id"
    t.index ["code"], name: "index_sale_orders_on_code"
    t.index ["deleted_at"], name: "index_sale_orders_on_deleted_at"
    t.index ["guid"], name: "index_sale_orders_on_guid"
    t.index ["legacy_order_id"], name: "index_sale_orders_on_legacy_order_id"
    t.index ["sys_user_id"], name: "index_sale_orders_on_sys_user_id"
  end

  create_table "sale_return_items", id: :integer, charset: "utf8mb4", collation: "utf8mb4_unicode_ci", options: "ENGINE=InnoDB ROW_FORMAT=DYNAMIC", force: :cascade do |t|
    t.bigint "sale_return_id"
    t.integer "item_id"
    t.float "quantity"
    t.float "cost_price"
    t.float "sale_price"
    t.float "total_cost_price"
    t.float "total_sale_price"
    t.integer "status"
    t.text "comment"
    t.datetime "created_at", precision: nil, null: false
    t.datetime "updated_at", precision: nil, null: false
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
    t.datetime "expiry_date", precision: nil
    t.float "remaining_quantity"
    t.float "extra_expence"
    t.float "extra_quantity"
    t.decimal "gst", precision: 15, scale: 2
    t.decimal "gst_amount", precision: 15, scale: 2
    t.datetime "inward_date", precision: nil
    t.datetime "closed_date", precision: nil
    t.float "panelty_pandri"
    t.float "rent_pandri"
    t.float "total_pandri_bill"
    t.float "marla"
    t.float "square_feet"
    t.float "thakadar_mazdoori"
    t.bigint "legacy_psi_id"
    t.datetime "deleted_at", precision: nil
    t.bigint "branch_id"
    t.index ["branch_id"], name: "index_sale_return_items_on_branch_id"
    t.index ["deleted_at"], name: "index_sale_return_items_on_deleted_at"
    t.index ["item_id"], name: "index_sale_return_items_on_item_id"
    t.index ["kind"], name: "index_sale_return_items_on_kind"
    t.index ["legacy_psi_id"], name: "index_sale_return_items_on_legacy_psi_id"
    t.index ["product_id"], name: "index_sale_return_items_on_product_id"
    t.index ["sale_return_id"], name: "index_sale_return_items_on_sale_return_id"
  end

  create_table "sale_returns", id: :integer, charset: "utf8mb4", collation: "utf8mb4_unicode_ci", options: "ENGINE=InnoDB ROW_FORMAT=DYNAMIC", force: :cascade do |t|
    t.integer "sys_user_id"
    t.integer "kind"
    t.float "total_bill"
    t.float "amount"
    t.float "discount_price"
    t.integer "status"
    t.text "comment"
    t.datetime "created_at", precision: nil, null: false
    t.datetime "updated_at", precision: nil, null: false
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
    t.datetime "g_d_date", precision: nil
    t.string "quantity"
    t.string "dispatched_to"
    t.datetime "despatch_date", precision: nil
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
    t.integer "sale_id"
    t.string "deposit_type"
    t.float "vat", default: 0.0
    t.float "vat_prct", default: 0.0
    t.datetime "start_date", precision: nil
    t.datetime "end_date", precision: nil
    t.string "makkah_hotel"
    t.string "madinah_hotel"
    t.datetime "deleted_at", precision: nil
    t.bigint "legacy_psd_id"
    t.bigint "branch_id"
    t.string "code"
    t.index ["account_id"], name: "index_sale_returns_on_account_id"
    t.index ["branch_id"], name: "index_sale_returns_on_branch_id"
    t.index ["code"], name: "index_sale_returns_on_code"
    t.index ["deleted_at"], name: "index_sale_returns_on_deleted_at"
    t.index ["kind"], name: "index_sale_returns_on_kind"
    t.index ["legacy_psd_id"], name: "index_sale_returns_on_legacy_psd_id"
    t.index ["order_id"], name: "index_sale_returns_on_order_id"
    t.index ["sale_id"], name: "index_sale_returns_on_sale_id"
    t.index ["staff_id"], name: "index_sale_returns_on_staff_id"
    t.index ["sys_user_id"], name: "index_sale_returns_on_sys_user_id"
  end

  create_table "sales", id: :integer, charset: "utf8mb4", collation: "utf8mb4_unicode_ci", options: "ENGINE=InnoDB ROW_FORMAT=DYNAMIC", force: :cascade do |t|
    t.integer "sys_user_id"
    t.integer "kind"
    t.float "total_bill"
    t.float "amount"
    t.float "discount_price"
    t.integer "status"
    t.text "comment"
    t.datetime "created_at", precision: nil, null: false
    t.datetime "updated_at", precision: nil, null: false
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
    t.datetime "g_d_date", precision: nil
    t.string "quantity"
    t.string "dispatched_to"
    t.datetime "despatch_date", precision: nil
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
    t.datetime "start_date", precision: nil
    t.datetime "end_date", precision: nil
    t.string "makkah_hotel"
    t.string "madinah_hotel"
    t.datetime "deleted_at", precision: nil
    t.bigint "legacy_psd_id"
    t.float "service_charge", default: 0.0
    t.bigint "branch_id"
    t.string "code"
    t.index ["account_id"], name: "index_sales_on_account_id"
    t.index ["branch_id"], name: "index_sales_on_branch_id"
    t.index ["code"], name: "index_sales_on_code"
    t.index ["deleted_at"], name: "index_sales_on_deleted_at"
    t.index ["kind"], name: "index_sales_on_kind"
    t.index ["legacy_psd_id"], name: "index_sales_on_legacy_psd_id"
    t.index ["order_id"], name: "index_sales_on_order_id"
    t.index ["staff_id"], name: "index_sales_on_staff_id"
    t.index ["sys_user_id"], name: "index_sales_on_sys_user_id"
  end

  create_table "serial_adjustments", charset: "utf8mb4", collation: "utf8mb4_unicode_ci", force: :cascade do |t|
    t.bigint "product_id", null: false
    t.string "kind", null: false
    t.string "batch"
    t.bigint "user_id"
    t.string "user_name"
    t.text "note"
    t.decimal "stock_at", precision: 15, scale: 4
    t.integer "in_stock_before"
    t.text "kept"
    t.text "filled"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.datetime "deleted_at"
    t.bigint "branch_id"
    t.index ["batch"], name: "index_serial_adjustments_on_batch"
    t.index ["branch_id"], name: "index_serial_adjustments_on_branch_id"
    t.index ["deleted_at"], name: "index_serial_adjustments_on_deleted_at"
    t.index ["product_id"], name: "index_serial_adjustments_on_product_id"
  end

  create_table "serial_numbers", charset: "utf8mb4", collation: "utf8mb4_unicode_ci", force: :cascade do |t|
    t.string "title"
    t.string "serial_type"
    t.bigint "product_id"
    t.bigint "product_warranty_id"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.string "side", limit: 10
    t.bigint "purchase_id"
    t.bigint "sale_id"
    t.bigint "sale_return_id"
    t.bigint "purchase_return_id"
    t.bigint "settlement_id"
    t.integer "sys_user_id"
    t.datetime "voucher_date"
    t.decimal "price", precision: 15, scale: 2
    t.bigint "serial_adjustment_id"
    t.bigint "branch_id"
    t.bigint "stock_transfer_id"
    t.index ["branch_id"], name: "index_serial_numbers_on_branch_id"
    t.index ["product_id"], name: "index_serial_numbers_on_product_id"
    t.index ["product_warranty_id"], name: "index_serial_numbers_on_product_warranty_id"
    t.index ["purchase_id"], name: "index_serial_numbers_on_purchase_id"
    t.index ["purchase_return_id"], name: "index_serial_numbers_on_purchase_return_id"
    t.index ["sale_id"], name: "index_serial_numbers_on_sale_id"
    t.index ["sale_return_id"], name: "index_serial_numbers_on_sale_return_id"
    t.index ["serial_adjustment_id"], name: "index_serial_numbers_on_serial_adjustment_id"
    t.index ["settlement_id"], name: "index_serial_numbers_on_settlement_id"
    t.index ["side", "voucher_date"], name: "index_serial_numbers_on_side_and_voucher_date"
    t.index ["stock_transfer_id"], name: "index_serial_numbers_on_stock_transfer_id"
    t.index ["sys_user_id"], name: "index_serial_numbers_on_sys_user_id"
    t.index ["title", "product_id"], name: "index_serial_numbers_on_title_and_product_id"
  end

  create_table "sessions", charset: "utf8mb4", collation: "utf8mb4_unicode_ci", force: :cascade do |t|
    t.string "session_id", null: false
    t.text "data"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.string "new_column_name"
    t.string "code"
    t.index ["session_id"], name: "index_sessions_on_session_id", unique: true
    t.index ["updated_at"], name: "index_sessions_on_updated_at"
  end

  create_table "settlement_items", charset: "utf8mb4", collation: "utf8mb4_unicode_ci", force: :cascade do |t|
    t.bigint "settlement_id"
    t.integer "product_id"
    t.integer "item_id"
    t.float "quantity"
    t.float "cost_price"
    t.float "sale_price"
    t.float "total_cost_price"
    t.float "total_sale_price"
    t.float "discount_price", default: 0.0
    t.float "extra_quantity"
    t.float "extra_expence"
    t.decimal "gst", precision: 15, scale: 2
    t.decimal "gst_amount", precision: 15, scale: 2
    t.integer "kind"
    t.integer "purchase_sale_type", default: 0
    t.integer "status"
    t.text "comment"
    t.datetime "expiry_date", precision: nil
    t.datetime "deleted_at", precision: nil
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.bigint "branch_id"
    t.index ["branch_id"], name: "index_settlement_items_on_branch_id"
    t.index ["deleted_at"], name: "index_settlement_items_on_deleted_at"
    t.index ["item_id"], name: "index_settlement_items_on_item_id"
    t.index ["product_id"], name: "index_settlement_items_on_product_id"
    t.index ["settlement_id"], name: "index_settlement_items_on_settlement_id"
  end

  create_table "settlements", charset: "utf8mb4", collation: "utf8mb4_unicode_ci", force: :cascade do |t|
    t.bigint "sys_user_id"
    t.bigint "account_id"
    t.bigint "order_id"
    t.integer "kind", default: 0
    t.integer "direction", default: 0
    t.decimal "amount", precision: 15, scale: 2, default: "0.0"
    t.string "reference_no"
    t.text "comment"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.bigint "staff_id"
    t.bigint "sale_id"
    t.bigint "purchase_id"
    t.integer "status"
    t.integer "with_gst"
    t.float "total_bill"
    t.float "discount_price", default: 0.0
    t.float "vat", default: 0.0
    t.float "vat_prct", default: 0.0
    t.float "carriage", default: 0.0
    t.float "loading", default: 0.0
    t.integer "voucher_id"
    t.string "user_name"
    t.string "bill_no"
    t.string "guid"
    t.string "deposit_type"
    t.string "destination"
    t.text "external_comments"
    t.datetime "deleted_at", precision: nil
    t.bigint "branch_id"
    t.string "code"
    t.index ["account_id"], name: "index_settlements_on_account_id"
    t.index ["branch_id"], name: "index_settlements_on_branch_id"
    t.index ["code"], name: "index_settlements_on_code"
    t.index ["deleted_at"], name: "index_settlements_on_deleted_at"
    t.index ["direction"], name: "index_settlements_on_direction"
    t.index ["kind"], name: "index_settlements_on_kind"
    t.index ["order_id"], name: "index_settlements_on_order_id"
    t.index ["purchase_id"], name: "index_settlements_on_purchase_id"
    t.index ["sale_id"], name: "index_settlements_on_sale_id"
    t.index ["staff_id"], name: "index_settlements_on_staff_id"
    t.index ["sys_user_id"], name: "index_settlements_on_sys_user_id"
  end

  create_table "sms_logs", charset: "utf8mb4", collation: "utf8mb4_unicode_ci", options: "ENGINE=InnoDB ROW_FORMAT=DYNAMIC", force: :cascade do |t|
    t.string "sms_from"
    t.text "sms_to"
    t.text "msg"
    t.text "sms_by"
    t.text "response"
    t.datetime "created_at", precision: nil, null: false
    t.datetime "updated_at", precision: nil, null: false
    t.string "new_column_name"
    t.string "code"
  end

  create_table "staff_deals", charset: "utf8mb4", collation: "utf8mb4_unicode_ci", options: "ENGINE=InnoDB ROW_FORMAT=DYNAMIC", force: :cascade do |t|
    t.bigint "staff_id"
    t.bigint "product_id"
    t.decimal "cost", precision: 10
    t.text "comment"
    t.datetime "created_at", precision: nil, null: false
    t.datetime "updated_at", precision: nil, null: false
    t.string "new_column_name"
    t.string "code"
    t.index ["product_id"], name: "index_staff_deals_on_product_id"
    t.index ["staff_id"], name: "index_staff_deals_on_staff_id"
  end

  create_table "staff_ledger_books", charset: "utf8mb4", collation: "utf8mb4_unicode_ci", options: "ENGINE=InnoDB ROW_FORMAT=DYNAMIC", force: :cascade do |t|
    t.bigint "staff_id"
    t.bigint "salary_id"
    t.bigint "salary_detail_id"
    t.decimal "debit", precision: 15, scale: 5
    t.decimal "credit", precision: 15, scale: 5
    t.decimal "balance", precision: 15, scale: 5
    t.text "comment"
    t.datetime "created_at", precision: nil, null: false
    t.datetime "updated_at", precision: nil, null: false
    t.integer "status"
    t.text "bank_detail"
    t.integer "payment_method"
    t.text "payment_detail"
    t.bigint "account_id"
    t.integer "transfer_entry_id"
    t.string "new_column_name"
    t.string "code"
    t.datetime "deleted_at", precision: nil
    t.float "max_credit"
    t.float "max_debit"
    t.index ["account_id"], name: "index_staff_ledger_books_on_account_id"
    t.index ["deleted_at", "created_at"], name: "idx_staff_ledger_books_deleted_created"
    t.index ["deleted_at"], name: "index_staff_ledger_books_on_deleted_at"
    t.index ["salary_detail_id"], name: "index_staff_ledger_books_on_salary_detail_id"
    t.index ["salary_id"], name: "index_staff_ledger_books_on_salary_id"
    t.index ["staff_id"], name: "index_staff_ledger_books_on_staff_id"
  end

  create_table "staff_raw_products", charset: "utf8mb4", collation: "utf8mb4_unicode_ci", options: "ENGINE=InnoDB ROW_FORMAT=DYNAMIC", force: :cascade do |t|
    t.bigint "staff_id"
    t.bigint "raw_product_id"
    t.datetime "created_at", precision: nil, null: false
    t.datetime "updated_at", precision: nil, null: false
    t.string "new_column_name"
    t.string "code"
    t.index ["raw_product_id"], name: "index_staff_raw_products_on_raw_product_id"
    t.index ["staff_id"], name: "index_staff_raw_products_on_staff_id"
  end

  create_table "staffs", id: :integer, charset: "utf8mb4", collation: "utf8mb4_unicode_ci", options: "ENGINE=InnoDB ROW_FORMAT=DYNAMIC", force: :cascade do |t|
    t.string "name"
    t.string "father"
    t.string "education"
    t.string "phone"
    t.string "address"
    t.string "cnic"
    t.date "date_of_joining"
    t.integer "yearly_increment"
    t.decimal "monthly_salary", precision: 15, scale: 5
    t.string "staff_department"
    t.integer "gender"
    t.decimal "advance_amount", precision: 15, scale: 5, default: "0.0"
    t.boolean "terminated", default: false
    t.datetime "terminated_at", precision: nil, default: -> { "CURRENT_TIMESTAMP" }
    t.boolean "deleted", default: false
    t.datetime "deleted_at", precision: nil
    t.datetime "created_at", precision: nil, null: false
    t.datetime "updated_at", precision: nil, null: false
    t.decimal "wage_rate", precision: 15, scale: 5, default: "0.0"
    t.text "comment"
    t.decimal "balance", precision: 15, scale: 5, default: "0.0"
    t.bigint "department_id"
    t.string "code"
    t.integer "staff_type"
    t.decimal "wage_debit", precision: 15, scale: 5
    t.float "raw_product_quantity", default: 0.0
    t.float "raw_product_quantity_tile", default: 0.0
    t.boolean "is_agent", default: false
    t.decimal "credit_limit", precision: 15, scale: 2
    t.index ["department_id"], name: "index_staffs_on_department_id"
  end

  create_table "sticky_notes", charset: "utf8mb4", collation: "utf8mb4_unicode_ci", force: :cascade do |t|
    t.string "title"
    t.text "content"
    t.integer "x_pos"
    t.integer "y_pos"
    t.string "color_code"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.integer "height", default: 150
    t.integer "width", default: 300
    t.bigint "user_id"
    t.string "new_column_name"
    t.string "code"
    t.index ["user_id"], name: "index_sticky_notes_on_user_id"
  end

  create_table "stock_transfer_items", charset: "utf8mb4", collation: "utf8mb4_unicode_ci", force: :cascade do |t|
    t.bigint "stock_transfer_id", null: false
    t.bigint "product_id"
    t.bigint "item_id"
    t.float "quantity", default: 0.0, null: false
    t.text "serial"
    t.text "comment"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.datetime "deleted_at"
    t.index ["deleted_at"], name: "index_stock_transfer_items_on_deleted_at"
    t.index ["item_id"], name: "index_stock_transfer_items_on_item_id"
    t.index ["product_id"], name: "index_stock_transfer_items_on_product_id"
    t.index ["stock_transfer_id"], name: "index_stock_transfer_items_on_stock_transfer_id"
  end

  create_table "stock_transfers", charset: "utf8mb4", collation: "utf8mb4_unicode_ci", force: :cascade do |t|
    t.integer "voucher_id"
    t.bigint "from_branch_id"
    t.bigint "to_branch_id"
    t.text "comment"
    t.bigint "created_by_id"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.datetime "deleted_at"
    t.index ["deleted_at"], name: "index_stock_transfers_on_deleted_at"
    t.index ["from_branch_id"], name: "index_stock_transfers_on_from_branch_id"
    t.index ["to_branch_id"], name: "index_stock_transfers_on_to_branch_id"
  end

  create_table "subscription_payments", charset: "utf8mb4", collation: "utf8mb4_0900_ai_ci", force: :cascade do |t|
    t.bigint "subscription_id", null: false
    t.date "period", null: false
    t.decimal "amount", precision: 12, scale: 2, default: "0.0", null: false
    t.integer "status", default: 0, null: false
    t.date "paid_on"
    t.string "payment_method"
    t.string "reference"
    t.text "notes"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.decimal "amount_paid", precision: 12, scale: 2, default: "0.0", null: false
    t.json "payments_log"
    t.string "invoice_number"
    t.date "issued_on"
    t.date "due_on"
    t.index ["invoice_number"], name: "idx_sub_payments_on_invoice_number", unique: true
    t.index ["subscription_id", "period"], name: "idx_sub_payments_on_sub_and_period", unique: true
    t.index ["subscription_id"], name: "index_subscription_payments_on_subscription_id"
  end

  create_table "subscriptions", charset: "utf8mb4", collation: "utf8mb4_0900_ai_ci", force: :cascade do |t|
    t.string "company_type", null: false
    t.integer "status", default: 0, null: false
    t.string "plan"
    t.decimal "amount", precision: 12, scale: 2
    t.date "started_on"
    t.date "expires_on"
    t.text "notes"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.string "company_name"
    t.index ["company_type"], name: "index_subscriptions_on_company_type", unique: true
  end

  create_table "sys_user_projects", charset: "utf8mb4", collation: "utf8mb4_unicode_ci", force: :cascade do |t|
    t.bigint "sys_user_id"
    t.bigint "project_id"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.string "new_column_name"
    t.string "code"
    t.index ["project_id"], name: "index_sys_user_projects_on_project_id"
    t.index ["sys_user_id"], name: "index_sys_user_projects_on_sys_user_id"
  end

  create_table "sys_users", id: :integer, charset: "utf8mb4", collation: "utf8mb4_unicode_ci", options: "ENGINE=InnoDB ROW_FORMAT=DYNAMIC", force: :cascade do |t|
    t.string "code"
    t.string "cnic"
    t.string "name"
    t.integer "user_type_id"
    t.integer "user_group"
    t.integer "status"
    t.string "occupation"
    t.integer "credit_status"
    t.decimal "credit_limit", precision: 15, scale: 2
    t.decimal "opening_balance", precision: 15, scale: 2
    t.datetime "created_at", precision: nil, null: false
    t.datetime "updated_at", precision: nil, null: false
    t.decimal "balance", precision: 15, scale: 2
    t.text "gst"
    t.text "ntn"
    t.string "father"
    t.string "nom_name"
    t.string "nom_father"
    t.string "nom_cnic"
    t.string "nom_relation"
    t.json "cms_data"
    t.boolean "for_crms"
    t.string "suffix"
    t.string "sold_by"
    t.string "submitted_by"
    t.datetime "deleted_at", precision: nil
    t.bigint "user_group_id"
    t.index ["deleted_at"], name: "index_sys_users_on_deleted_at"
    t.index ["user_group_id"], name: "index_sys_users_on_user_group_id"
    t.index ["user_type_id"], name: "index_sys_users_on_user_type_id"
  end

  create_table "task_types", charset: "utf8mb4", collation: "utf8mb4_unicode_ci", force: :cascade do |t|
    t.string "title"
    t.string "code"
    t.text "comment"
    t.datetime "deleted_at", precision: nil
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["deleted_at"], name: "index_task_types_on_deleted_at"
  end

  create_table "user_abilities", id: :integer, charset: "utf8mb4", collation: "utf8mb4_unicode_ci", options: "ENGINE=InnoDB ROW_FORMAT=DYNAMIC", force: :cascade do |t|
    t.integer "roles_mask"
    t.integer "user_id"
    t.datetime "created_at", precision: nil, null: false
    t.datetime "updated_at", precision: nil, null: false
    t.index ["user_id"], name: "index_user_abilities_on_user_id"
  end

  create_table "user_groups", charset: "utf8mb4", collation: "utf8mb4_unicode_ci", force: :cascade do |t|
    t.string "title"
    t.text "comment"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.string "new_column_name"
    t.string "code"
    t.datetime "deleted_at", precision: nil
    t.index ["deleted_at"], name: "index_user_groups_on_deleted_at"
  end

  create_table "user_permissions", charset: "utf8mb4", collation: "utf8mb4_unicode_ci", force: :cascade do |t|
    t.string "module"
    t.boolean "can_create", default: false
    t.boolean "can_read", default: false
    t.boolean "can_update", default: false
    t.boolean "can_delete", default: false
    t.boolean "can_accessed", default: true
    t.boolean "is_hidden"
    t.boolean "can_download_pdf"
    t.boolean "can_download_csv"
    t.boolean "can_send_email"
    t.boolean "can_import_export"
    t.bigint "user_id"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.string "new_column_name"
    t.string "code"
    t.index ["user_id"], name: "index_user_permissions_on_user_id"
  end

  create_table "user_types", id: :integer, charset: "utf8mb4", collation: "utf8mb4_unicode_ci", options: "ENGINE=InnoDB ROW_FORMAT=DYNAMIC", force: :cascade do |t|
    t.string "title"
    t.string "code"
    t.float "discount_by_percentage"
    t.float "discount_by_amount"
    t.text "comment"
    t.datetime "created_at", precision: nil, null: false
    t.datetime "updated_at", precision: nil, null: false
    t.datetime "deleted_at", precision: nil
    t.float "gst", default: 0.0
    t.index ["deleted_at"], name: "index_user_types_on_deleted_at"
  end

  create_table "users", id: :integer, charset: "utf8mb4", collation: "utf8mb4_unicode_ci", options: "ENGINE=InnoDB ROW_FORMAT=DYNAMIC", force: :cascade do |t|
    t.string "email", null: false
    t.string "encrypted_password", null: false
    t.string "reset_password_token"
    t.datetime "reset_password_sent_at", precision: nil
    t.datetime "remember_created_at", precision: nil
    t.integer "sign_in_count", default: 0, null: false
    t.datetime "current_sign_in_at", precision: nil
    t.datetime "last_sign_in_at", precision: nil
    t.integer "failed_attempts", default: 0, null: false
    t.string "unlock_token"
    t.datetime "locked_at", precision: nil
    t.datetime "created_at", precision: nil, null: false
    t.datetime "updated_at", precision: nil, null: false
    t.integer "roles_mask"
    t.string "name"
    t.string "user_name"
    t.string "father_name"
    t.string "city"
    t.string "phone"
    t.string "fax"
    t.text "address"
    t.integer "created_by_id"
    t.string "company_type"
    t.text "email_to"
    t.text "email_cc"
    t.text "email_bcc"
    t.boolean "permission_updated", default: false
    t.json "extra_settings"
    t.boolean "can_permit", default: false
    t.json "company_list"
    t.boolean "show_accounts"
    t.integer "user_roles"
    t.datetime "deleted_at", precision: nil
    t.bigint "manager_id"
    t.string "authentication_token", limit: 64
    t.string "current_sign_in_ip"
    t.string "last_sign_in_ip"
    t.index ["authentication_token"], name: "index_users_on_authentication_token", unique: true
    t.index ["deleted_at"], name: "index_users_on_deleted_at"
    t.index ["email"], name: "index_users_on_email", unique: true
    t.index ["manager_id"], name: "index_users_on_manager_id"
    t.index ["reset_password_token"], name: "index_users_on_reset_password_token", unique: true
    t.index ["user_name"], name: "index_users_on_user_name", unique: true
  end

  create_table "versions", charset: "utf8mb4", collation: "utf8mb4_unicode_ci", options: "ENGINE=InnoDB ROW_FORMAT=DYNAMIC", force: :cascade do |t|
    t.string "item_type"
    t.string "{:null=>false, :limit=>191}"
    t.bigint "item_id", null: false
    t.string "event", null: false
    t.string "whodunnit"
    t.text "object", size: :long
    t.datetime "created_at", precision: nil
    t.text "object_changes"
    t.index ["item_type", "item_id"], name: "index_versions_on_item_type_and_item_id"
  end

  create_table "voucher_code_counters", charset: "utf8mb4", collation: "utf8mb4_unicode_ci", force: :cascade do |t|
    t.string "document", null: false
    t.integer "last_number", default: 0, null: false
    t.index ["document"], name: "index_voucher_code_counters_on_document", unique: true
  end

  create_table "warranties", charset: "utf8mb4", collation: "utf8mb4_unicode_ci", options: "ENGINE=InnoDB ROW_FORMAT=DYNAMIC", force: :cascade do |t|
    t.text "serial_number"
    t.text "comment"
    t.bigint "product_id"
    t.datetime "created_at", precision: nil, null: false
    t.datetime "updated_at", precision: nil, null: false
    t.string "new_column_name"
    t.string "code"
    t.index ["product_id"], name: "index_warranties_on_product_id"
  end

  create_table "warranties_in", charset: "utf8mb4", collation: "utf8mb4_unicode_ci", force: :cascade do |t|
    t.bigint "serial_number_id"
    t.string "title"
    t.string "serial_type"
    t.bigint "product_id"
    t.bigint "product_warranty_id"
    t.bigint "purchase_id"
    t.bigint "purchase_return_id"
    t.bigint "settlement_id"
    t.integer "sys_user_id"
    t.datetime "voucher_date"
    t.decimal "price", precision: 15, scale: 2
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.bigint "sale_id"
    t.bigint "sale_return_id"
    t.bigint "serial_adjustment_id"
    t.bigint "stock_transfer_id"
    t.index ["product_id"], name: "index_warranties_in_on_product_id"
    t.index ["product_warranty_id"], name: "index_warranties_in_on_product_warranty_id"
    t.index ["purchase_id"], name: "index_warranties_in_on_purchase_id"
    t.index ["purchase_return_id"], name: "index_warranties_in_on_purchase_return_id"
    t.index ["sale_id"], name: "index_warranties_in_on_sale_id"
    t.index ["sale_return_id"], name: "index_warranties_in_on_sale_return_id"
    t.index ["serial_adjustment_id"], name: "index_warranties_in_on_serial_adjustment_id"
    t.index ["serial_number_id"], name: "index_warranties_in_on_serial_number_id", unique: true
    t.index ["settlement_id"], name: "index_warranties_in_on_settlement_id"
    t.index ["stock_transfer_id"], name: "index_warranties_in_on_stock_transfer_id"
    t.index ["sys_user_id"], name: "index_warranties_in_on_sys_user_id"
    t.index ["title", "product_id"], name: "index_warranties_in_on_title_and_product_id"
    t.index ["voucher_date"], name: "index_warranties_in_on_voucher_date"
  end

  create_table "warranties_out", charset: "utf8mb4", collation: "utf8mb4_unicode_ci", force: :cascade do |t|
    t.bigint "serial_number_id"
    t.string "title"
    t.string "serial_type"
    t.bigint "product_id"
    t.bigint "product_warranty_id"
    t.bigint "sale_id"
    t.bigint "sale_return_id"
    t.bigint "settlement_id"
    t.integer "sys_user_id"
    t.datetime "voucher_date"
    t.decimal "price", precision: 15, scale: 2
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.bigint "purchase_id"
    t.bigint "purchase_return_id"
    t.bigint "serial_adjustment_id"
    t.bigint "stock_transfer_id"
    t.index ["product_id"], name: "index_warranties_out_on_product_id"
    t.index ["product_warranty_id"], name: "index_warranties_out_on_product_warranty_id"
    t.index ["purchase_id"], name: "index_warranties_out_on_purchase_id"
    t.index ["purchase_return_id"], name: "index_warranties_out_on_purchase_return_id"
    t.index ["sale_id"], name: "index_warranties_out_on_sale_id"
    t.index ["sale_return_id"], name: "index_warranties_out_on_sale_return_id"
    t.index ["serial_adjustment_id"], name: "index_warranties_out_on_serial_adjustment_id"
    t.index ["serial_number_id"], name: "index_warranties_out_on_serial_number_id", unique: true
    t.index ["settlement_id"], name: "index_warranties_out_on_settlement_id"
    t.index ["stock_transfer_id"], name: "index_warranties_out_on_stock_transfer_id"
    t.index ["sys_user_id"], name: "index_warranties_out_on_sys_user_id"
    t.index ["title", "product_id"], name: "index_warranties_out_on_title_and_product_id"
    t.index ["voucher_date"], name: "index_warranties_out_on_voucher_date"
  end

  create_table "whatsapp_archived_chats", charset: "utf8mb4", collation: "utf8mb4_unicode_ci", force: :cascade do |t|
    t.string "company", null: false
    t.string "instance", null: false
    t.text "jids", null: false
    t.integer "archived_by_id"
    t.string "archived_by_name", limit: 100
    t.datetime "archived_at", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["company"], name: "index_whatsapp_archived_chats_on_company"
  end

  create_table "whatsapp_calls", charset: "utf8mb4", collation: "utf8mb4_unicode_ci", force: :cascade do |t|
    t.string "company", null: false
    t.integer "whatsapp_number_id"
    t.string "instance", null: false
    t.string "call_id", limit: 128, null: false
    t.string "direction", limit: 10, null: false
    t.string "phone", limit: 20
    t.string "push_name"
    t.string "status", limit: 12, default: "ringing", null: false
    t.text "offer_sdp"
    t.integer "started_by_user_id"
    t.integer "answered_by_user_id"
    t.datetime "answered_at"
    t.datetime "ended_at"
    t.integer "duration"
    t.string "error"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.string "recording_format", limit: 4
    t.bigint "recording_size"
    t.boolean "video", default: false, null: false
    t.string "remote_jid", limit: 80
    t.index ["call_id"], name: "index_whatsapp_calls_on_call_id"
    t.index ["company", "phone", "created_at"], name: "index_whatsapp_calls_on_company_and_phone_and_created_at"
    t.index ["instance", "call_id"], name: "index_whatsapp_calls_on_instance_and_call_id", unique: true
    t.index ["instance", "created_at"], name: "index_whatsapp_calls_on_instance_and_created_at"
    t.index ["instance", "status"], name: "index_whatsapp_calls_on_instance_and_status"
  end

  create_table "whatsapp_contacts", charset: "utf8mb4", collation: "utf8mb4_unicode_ci", force: :cascade do |t|
    t.string "company", null: false
    t.string "phone", limit: 20, null: false
    t.string "tail", limit: 10, null: false
    t.string "name", limit: 100, null: false
    t.json "on_phones"
    t.string "phone_error"
    t.integer "saved_by_user_id"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["company", "phone"], name: "index_whatsapp_contacts_on_company_and_phone", unique: true
    t.index ["company", "tail"], name: "index_whatsapp_contacts_on_company_and_tail"
  end

  create_table "whatsapp_group_messages", charset: "utf8mb4", collation: "utf8mb4_unicode_ci", force: :cascade do |t|
    t.string "company", null: false
    t.string "instance", null: false
    t.string "message_id", limit: 100, null: false
    t.string "remote_jid", limit: 80, null: false
    t.string "sender_jid", limit: 80
    t.string "push_name"
    t.boolean "from_me", default: false, null: false
    t.text "body", null: false
    t.datetime "sent_at", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["instance", "message_id"], name: "index_whatsapp_group_messages_on_instance_and_message_id", unique: true
    t.index ["instance", "remote_jid", "sent_at"], name: "index_whatsapp_group_messages_on_instance_jid_sent_at"
  end

  create_table "whatsapp_media_files", charset: "utf8mb4", collation: "utf8mb4_unicode_ci", force: :cascade do |t|
    t.string "company", null: false
    t.integer "whatsapp_number_id"
    t.string "instance", null: false
    t.string "message_id", limit: 100, null: false
    t.string "chat_jid", limit: 80
    t.string "kind", limit: 10, null: false
    t.string "status", limit: 10, null: false
    t.string "content_type", limit: 100
    t.string "file_name"
    t.string "sha256", limit: 64
    t.bigint "byte_size"
    t.bigint "original_size"
    t.integer "attempts", default: 0, null: false
    t.string "error"
    t.datetime "message_at"
    t.datetime "expires_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["company", "status", "kind"], name: "index_whatsapp_media_files_on_company_and_status_and_kind"
    t.index ["expires_at"], name: "index_whatsapp_media_files_on_expires_at"
    t.index ["instance", "message_id"], name: "index_whatsapp_media_files_on_instance_and_message_id", unique: true
    t.index ["sha256"], name: "index_whatsapp_media_files_on_sha256"
  end

  create_table "whatsapp_messages", charset: "utf8mb4", collation: "utf8mb4_unicode_ci", force: :cascade do |t|
    t.string "company", null: false
    t.integer "whatsapp_number_id"
    t.string "instance", null: false
    t.string "message_id", limit: 100, null: false
    t.string "remote_jid", limit: 80
    t.string "phone", limit: 20
    t.boolean "from_me", default: false, null: false
    t.string "push_name"
    t.string "kind", limit: 20
    t.boolean "media", default: false, null: false
    t.text "body"
    t.string "file_name"
    t.text "thumb", size: :medium
    t.string "status", limit: 12
    t.integer "sent_by_user_id"
    t.datetime "sent_at", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.string "media_ref", limit: 64
    t.index ["company", "from_me", "sent_at"], name: "index_whatsapp_messages_on_company_from_me_sent_at"
    t.index ["company", "phone", "sent_at"], name: "index_whatsapp_messages_on_company_and_phone_and_sent_at"
    t.index ["instance", "message_id"], name: "index_whatsapp_messages_on_instance_and_message_id", unique: true
    t.index ["instance", "remote_jid", "sent_at"], name: "index_whatsapp_messages_on_instance_and_remote_jid_and_sent_at"
  end

  create_table "whatsapp_numbers", charset: "utf8mb4", collation: "utf8mb4_unicode_ci", force: :cascade do |t|
    t.string "company", null: false
    t.string "label", limit: 60, null: false
    t.string "instance", null: false
    t.boolean "is_default", default: false, null: false
    t.json "user_ids"
    t.string "phone", limit: 20
    t.string "profile_name"
    t.integer "created_by_id"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.string "provider", limit: 10, default: "evolution", null: false
    t.string "phone_number_id", limit: 32
    t.string "waba_id", limit: 32
    t.text "access_token_ciphertext"
    t.text "pin_ciphertext"
    t.datetime "token_expires_at"
    t.string "registration_error"
    t.boolean "auto_leads", default: true, null: false
    t.json "media_backfill"
    t.datetime "voice_linked_at"
    t.string "voice_phone", limit: 20
    t.index ["company"], name: "index_whatsapp_numbers_on_company"
    t.index ["instance"], name: "index_whatsapp_numbers_on_instance", unique: true
    t.index ["phone_number_id"], name: "index_whatsapp_numbers_on_phone_number_id", unique: true
  end

  create_table "whatsapp_pins", charset: "utf8mb4", collation: "utf8mb4_unicode_ci", force: :cascade do |t|
    t.string "company", null: false
    t.string "instance", null: false
    t.string "message_id", limit: 128
    t.text "jids", null: false
    t.string "body", limit: 300
    t.string "author", limit: 100
    t.boolean "from_me", default: false, null: false
    t.datetime "sent_at"
    t.integer "pinned_by_id"
    t.string "pinned_by_name", limit: 100
    t.datetime "pinned_at", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["instance", "message_id"], name: "index_whatsapp_pins_on_instance_and_message_id"
  end

  create_table "whatsapp_scheduled_messages", charset: "utf8mb4", collation: "utf8mb4_unicode_ci", force: :cascade do |t|
    t.string "company", null: false
    t.integer "whatsapp_number_id", null: false
    t.string "instance", null: false
    t.string "jid", limit: 80, null: false
    t.string "phone", limit: 20
    t.string "chat_name", limit: 100
    t.text "body", null: false
    t.datetime "send_at", null: false
    t.boolean "cancel_on_reply", default: true, null: false
    t.string "status", limit: 12, default: "scheduled", null: false
    t.string "error"
    t.string "message_id", limit: 100
    t.datetime "claimed_at"
    t.datetime "sent_at"
    t.datetime "dismissed_at"
    t.integer "created_by_id"
    t.integer "cancelled_by_id"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["company", "status"], name: "index_whatsapp_scheduled_on_company_and_status"
    t.index ["instance", "status"], name: "index_whatsapp_scheduled_on_instance_and_status"
    t.index ["status", "send_at"], name: "index_whatsapp_scheduled_on_status_and_send_at"
  end

  create_table "whatsapp_settings", charset: "utf8mb4", collation: "utf8mb4_unicode_ci", force: :cascade do |t|
    t.string "company", null: false
    t.string "lead_mode", limit: 10, default: "off", null: false
    t.integer "lead_source_id"
    t.integer "updated_by_id"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.boolean "welcome_enabled", default: false, null: false
    t.text "welcome_message"
    t.boolean "cloud_api_enabled", default: false, null: false
    t.boolean "share_all_chats", default: false, null: false
    t.boolean "call_recording", default: false, null: false
    t.bigint "agent_alert_number_id"
    t.index ["company"], name: "index_whatsapp_settings_on_company", unique: true
  end

  create_table "whatsapp_stickers", charset: "utf8mb4", collation: "utf8mb4_unicode_ci", force: :cascade do |t|
    t.string "company", null: false
    t.string "sha256", limit: 64, null: false
    t.string "content_type", limit: 40, null: false
    t.integer "byte_size", null: false
    t.binary "data", size: :medium, null: false
    t.integer "created_by_id"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["company", "sha256"], name: "index_whatsapp_stickers_on_company_and_sha256", unique: true
  end

  create_table "whatsapp_templates", charset: "utf8mb4", collation: "utf8mb4_unicode_ci", force: :cascade do |t|
    t.string "company", null: false
    t.string "title", limit: 60, null: false
    t.text "body", null: false
    t.integer "created_by_id"
    t.integer "updated_by_id"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.binary "media_data", size: :long
    t.string "media_name"
    t.string "media_type", limit: 100
    t.integer "media_size"
    t.index ["company", "title"], name: "index_whatsapp_templates_on_company_and_title", unique: true
  end

  add_foreign_key "accounts", "account_types"
  add_foreign_key "active_storage_attachments", "active_storage_blobs", column: "blob_id"
  add_foreign_key "contract_versions", "contracts"
  add_foreign_key "contracts", "contract_types"
  add_foreign_key "expense_entries", "sys_users", column: "supplier_id"
  add_foreign_key "expense_types", "expense_types", column: "parent_id", on_delete: :nullify
  add_foreign_key "expenses", "accounts"
  add_foreign_key "expenses", "expense_types"
  add_foreign_key "expenses", "sys_users", column: "supplier_id"
  add_foreign_key "follow_ups", "task_types"
  add_foreign_key "investments", "accounts"
  add_foreign_key "items", "item_types"
  add_foreign_key "items", "product_categories"
  add_foreign_key "items", "product_groups"
  add_foreign_key "items", "product_sub_categories"
  add_foreign_key "leads", "client_statuses"
  add_foreign_key "leads", "deal_types"
  add_foreign_key "leads", "lead_projects"
  add_foreign_key "leads", "lead_sources"
  add_foreign_key "leads", "lead_statuses"
  add_foreign_key "ledger_books", "sys_users"
  add_foreign_key "materials", "items"
  add_foreign_key "materials", "productions"
  add_foreign_key "materials", "products"
  add_foreign_key "product_sub_categories", "product_categories"
  add_foreign_key "production_blocks", "production_block_types"
  add_foreign_key "productions", "products"
  add_foreign_key "products", "product_groups"
  add_foreign_key "property_installments", "property_plans"
  add_foreign_key "purchase_sale_details", "accounts"
  add_foreign_key "purchase_sale_details", "sys_users"
  add_foreign_key "purchase_sale_hotel_details", "purchase_sale_details"
  add_foreign_key "purchase_sale_items", "items"
  add_foreign_key "purchase_sale_items", "products"
  add_foreign_key "purchase_sale_items", "purchase_sale_details"
  add_foreign_key "salaries", "accounts"
  add_foreign_key "salaries", "staffs"
  add_foreign_key "sys_users", "user_groups"
  add_foreign_key "sys_users", "user_types"
  add_foreign_key "user_abilities", "users"
end
