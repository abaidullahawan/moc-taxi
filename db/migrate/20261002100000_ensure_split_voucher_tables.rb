# Creates the split voucher tables (sales, purchases, sale_returns,
# purchase_returns and their line tables) on tenants that do not have them,
# and adds any column or index they lack. Since the move off
# purchase_sale_details every screen and report reads these tables, and
# VoucherSplit::Backfill copies the legacy vouchers into them.
#
# No migration ever created them: tenants built from a schema load have them,
# while tenants restored from a dump or created before them (production_f99a,
# production_etimad, production_aazestate) do not, or only in part. The
# definitions below are the current schema's.
#
# Every table, column and index is added only when missing, so the migration
# runs on complete tenants as a no-op. Columns added to a table that already
# has rows are added nullable: a NOT NULL column without a default cannot be
# added to existing rows.
class EnsureSplitVoucherTables < ActiveRecord::Migration[7.1]
  # Collects a table's definition from schema.rb-style calls (t.string ...,
  # t.index ...), so the tables below read like db/schema.rb.
  class Definition
    attr_reader :columns, :indexes

    def initialize
      @columns = []
      @indexes = []
    end

    %i[string text integer bigint float decimal datetime date boolean].each do |type|
      define_method(type) { |name, **options| @columns << [name, type, options] }
    end

    def index(columns, **options)
      @indexes << [columns, options]
    end
  end

  # The tables that name a voucher by its split table's key.
  LINKED_TABLES = %w[ledger_books salary_details product_warranties].freeze
  VOUCHER_KEYS = %w[purchase_id sale_id sale_return_id purchase_return_id].freeze

  def up
    ensure_table "purchases" do |t|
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
      t.index ["account_id"], name: "index_purchases_on_account_id"
      t.index ["deleted_at"], name: "index_purchases_on_deleted_at"
      t.index ["kind"], name: "index_purchases_on_kind"
      t.index ["legacy_psd_id"], name: "index_purchases_on_legacy_psd_id"
      t.index ["order_id"], name: "index_purchases_on_order_id"
      t.index ["staff_id"], name: "index_purchases_on_staff_id"
      t.index ["sys_user_id"], name: "index_purchases_on_sys_user_id"
    end

    ensure_table "purchase_items" do |t|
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
      t.index ["deleted_at"], name: "index_purchase_items_on_deleted_at"
      t.index ["item_id"], name: "index_purchase_items_on_item_id"
      t.index ["kind"], name: "index_purchase_items_on_kind"
      t.index ["legacy_psi_id"], name: "index_purchase_items_on_legacy_psi_id"
      t.index ["product_id"], name: "index_purchase_items_on_product_id"
      t.index ["purchase_id"], name: "index_purchase_items_on_purchase_id"
    end

    ensure_table "purchase_returns" do |t|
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
      t.index ["account_id"], name: "index_purchase_returns_on_account_id"
      t.index ["deleted_at"], name: "index_purchase_returns_on_deleted_at"
      t.index ["kind"], name: "index_purchase_returns_on_kind"
      t.index ["legacy_psd_id"], name: "index_purchase_returns_on_legacy_psd_id"
      t.index ["order_id"], name: "index_purchase_returns_on_order_id"
      t.index ["purchase_id"], name: "index_purchase_returns_on_purchase_id"
      t.index ["staff_id"], name: "index_purchase_returns_on_staff_id"
      t.index ["sys_user_id"], name: "index_purchase_returns_on_sys_user_id"
    end

    ensure_table "purchase_return_items" do |t|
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
      t.index ["deleted_at"], name: "index_purchase_return_items_on_deleted_at"
      t.index ["item_id"], name: "index_purchase_return_items_on_item_id"
      t.index ["kind"], name: "index_purchase_return_items_on_kind"
      t.index ["legacy_psi_id"], name: "index_purchase_return_items_on_legacy_psi_id"
      t.index ["product_id"], name: "index_purchase_return_items_on_product_id"
      t.index ["purchase_return_id"], name: "index_purchase_return_items_on_purchase_return_id"
    end

    ensure_table "sales" do |t|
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
      t.index ["account_id"], name: "index_sales_on_account_id"
      t.index ["deleted_at"], name: "index_sales_on_deleted_at"
      t.index ["kind"], name: "index_sales_on_kind"
      t.index ["legacy_psd_id"], name: "index_sales_on_legacy_psd_id"
      t.index ["order_id"], name: "index_sales_on_order_id"
      t.index ["staff_id"], name: "index_sales_on_staff_id"
      t.index ["sys_user_id"], name: "index_sales_on_sys_user_id"
    end

    ensure_table "sale_items" do |t|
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
      t.index ["deleted_at"], name: "index_sale_items_on_deleted_at"
      t.index ["item_id"], name: "index_sale_items_on_item_id"
      t.index ["kind"], name: "index_sale_items_on_kind"
      t.index ["legacy_psi_id"], name: "index_sale_items_on_legacy_psi_id"
      t.index ["product_id"], name: "index_sale_items_on_product_id"
      t.index ["sale_id"], name: "index_sale_items_on_sale_id"
    end

    ensure_table "sale_returns" do |t|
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
      t.index ["account_id"], name: "index_sale_returns_on_account_id"
      t.index ["deleted_at"], name: "index_sale_returns_on_deleted_at"
      t.index ["kind"], name: "index_sale_returns_on_kind"
      t.index ["legacy_psd_id"], name: "index_sale_returns_on_legacy_psd_id"
      t.index ["order_id"], name: "index_sale_returns_on_order_id"
      t.index ["sale_id"], name: "index_sale_returns_on_sale_id"
      t.index ["staff_id"], name: "index_sale_returns_on_staff_id"
      t.index ["sys_user_id"], name: "index_sale_returns_on_sys_user_id"
    end

    ensure_table "sale_return_items" do |t|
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
      t.index ["deleted_at"], name: "index_sale_return_items_on_deleted_at"
      t.index ["item_id"], name: "index_sale_return_items_on_item_id"
      t.index ["kind"], name: "index_sale_return_items_on_kind"
      t.index ["legacy_psi_id"], name: "index_sale_return_items_on_legacy_psi_id"
      t.index ["product_id"], name: "index_sale_return_items_on_product_id"
      t.index ["sale_return_id"], name: "index_sale_return_items_on_sale_return_id"
    end

    LINKED_TABLES.each do |table|
      next unless table_exists?(table)

      VOUCHER_KEYS.each do |key|
        add_column table, key, :bigint unless column_exists?(table, key)
        add_index table, key unless index_exists?(table, key)
      end
    end
  end

  # Nothing to undo: on most tenants these tables predate this migration, and
  # dropping them would lose their vouchers.
  def down; end

  private

  def ensure_table(name)
    definition = Definition.new
    yield definition

    existed = table_exists?(name)
    create_table(name, id: :integer, charset: 'utf8mb4', collation: 'utf8mb4_unicode_ci') unless existed
    definition.columns.each do |column, type, options|
      next if column_exists?(name, column)

      add_column name, column, type, **(existed ? options.except(:null) : options)
    end
    definition.indexes.each do |columns, options|
      add_index name, columns, **options unless index_exists?(name, columns) || index_name_exists?(name, options[:name])
    end
  end
end
