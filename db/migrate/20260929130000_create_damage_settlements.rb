# Damage / Settlement vouchers (Sales and Purchase menus): damaged goods taken
# back from a customer or sent back to a supplier, and/or an amount settled
# with them against an invoice. `settlements` mirrors the split voucher headers
# (sales, sale_returns, ...) and `settlement_items` their lines, because the
# model runs on the same VoucherHeader / VoucherLineItem stack.
#
# Some databases already carry an empty `settlements` table from an earlier
# attempt that was never committed (party, account, order, kind, direction,
# amount, reference_no, comment). It is extended rather than recreated, so the
# migration runs on either; columns it already has keep their types.
#
# Tenants' schemas differ (aazestate_production, restored from a dump, lacks
# tables others have), and one failing tenant stops db:migrate for every tenant
# after it, so a linked table a tenant does not have is skipped.
class CreateDamageSettlements < ActiveRecord::Migration[6.1]
  HEADER_COLUMNS = {
    sys_user_id: [:bigint], account_id: [:bigint], order_id: [:bigint], staff_id: [:bigint],
    sale_id: [:bigint], purchase_id: [:bigint],
    kind: [:integer, { default: 0 }], direction: [:integer, { default: 0 }],
    status: [:integer], with_gst: [:integer],
    total_bill: [:float], amount: [:float], discount_price: [:float, { default: 0.0 }],
    vat: [:float, { default: 0.0 }], vat_prct: [:float, { default: 0.0 }],
    carriage: [:float, { default: 0.0 }], loading: [:float, { default: 0.0 }],
    voucher_id: [:integer], user_name: [:string], bill_no: [:string], reference_no: [:string],
    guid: [:string], deposit_type: [:string], destination: [:string],
    comment: [:text], external_comments: [:text],
    deleted_at: [:datetime]
  }.freeze

  HEADER_INDEXES = %i[sys_user_id account_id order_id staff_id sale_id purchase_id kind direction deleted_at].freeze

  # Tables whose rows belong to a voucher by a <voucher>_id column
  # (VoucherHeader: has_one :ledger_book, has_many :salary_details /
  # :product_warranties), as they already do for sale_return_id etc.
  LINKED_TABLES = %i[ledger_books salary_details product_warranties].freeze

  def up
    create_table(:settlements) { |t| t.timestamps } unless table_exists?(:settlements)
    HEADER_COLUMNS.each do |name, (type, options)|
      add_column :settlements, name, type, **(options || {}) unless column_exists?(:settlements, name)
    end
    HEADER_INDEXES.each do |name|
      add_index :settlements, name unless index_exists?(:settlements, name)
    end

    unless table_exists?(:settlement_items)
      create_table :settlement_items do |t|
        t.bigint :settlement_id
        t.integer :product_id
        t.integer :item_id
        t.float :quantity
        t.float :cost_price
        t.float :sale_price
        t.float :total_cost_price
        t.float :total_sale_price
        t.float :discount_price, default: 0.0
        t.float :extra_quantity
        t.float :extra_expence
        t.decimal :gst, precision: 15, scale: 2
        t.decimal :gst_amount, precision: 15, scale: 2
        t.integer :kind
        t.integer :purchase_sale_type, default: 0
        t.integer :status
        t.text :comment
        t.datetime :expiry_date
        t.datetime :deleted_at
        t.timestamps
      end
      add_index :settlement_items, :settlement_id
      add_index :settlement_items, :product_id
      add_index :settlement_items, :item_id
      add_index :settlement_items, :deleted_at
    end

    LINKED_TABLES.each do |table|
      next unless table_exists?(table)

      add_column table, :settlement_id, :bigint unless column_exists?(table, :settlement_id)
      add_index table, :settlement_id unless index_exists?(table, :settlement_id)
    end
  end

  def down
    LINKED_TABLES.each do |table|
      remove_column table, :settlement_id if table_exists?(table) && column_exists?(table, :settlement_id)
    end
    drop_table :settlement_items if table_exists?(:settlement_items)
    drop_table :settlements if table_exists?(:settlements)
  end
end
