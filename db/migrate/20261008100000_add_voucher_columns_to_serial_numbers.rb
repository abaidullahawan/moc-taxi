# serial_numbers becomes the one-row-per-serial index behind the Purchase
# warranties and Sale warranties pages: each row names its side, the voucher it
# came in or went out on, the party, the voucher date and the line price, so a
# serial is found by an indexed lookup instead of a LIKE over the
# product_warranties text boxes. WarrantySerials keeps it in sync and
# `bin/rails warranty_serials:rebuild` fills it for existing data.
#
# products.warranty_months gives each serial a warranty expiry (voucher date +
# months).
#
# Tenant schemas differ, so every step is guarded on its own (MySQL does not
# roll DDL back; a half-run must finish on a retry).
class AddVoucherColumnsToSerialNumbers < ActiveRecord::Migration[7.1]
  VOUCHER_KEYS = %i[purchase_id sale_id sale_return_id purchase_return_id settlement_id].freeze

  def up
    unless table_exists?(:serial_numbers)
      create_table :serial_numbers do |t|
        t.string :title
        t.string :serial_type
        t.bigint :product_id
        t.bigint :product_warranty_id
        t.timestamps
      end
    end

    add_column :serial_numbers, :side, :string, limit: 10 unless column_exists?(:serial_numbers, :side)
    VOUCHER_KEYS.each do |key|
      add_column :serial_numbers, key, :bigint unless column_exists?(:serial_numbers, key)
    end   
    add_column :serial_numbers, :sys_user_id, :integer unless column_exists?(:serial_numbers, :sys_user_id)
    add_column :serial_numbers, :voucher_date, :datetime unless column_exists?(:serial_numbers, :voucher_date)
    add_column :serial_numbers, :price, :decimal, precision: 15, scale: 2 unless column_exists?(:serial_numbers, :price)

    add_index_once :serial_numbers, :product_id
    add_index_once :serial_numbers, :product_warranty_id
    add_index_once :serial_numbers, %i[side voucher_date]
    add_index_once :serial_numbers, %i[title product_id]
    add_index_once :serial_numbers, :sys_user_id
    VOUCHER_KEYS.each { |key| add_index_once :serial_numbers, key }

    if table_exists?(:products) && !column_exists?(:products, :warranty_months)
      add_column :products, :warranty_months, :integer
    end
  end

  # The columns are only ever added here, but serial_numbers itself predates
  # this migration, so only what it added is removed.
  def down
    remove_column :products, :warranty_months if column_exists?(:products, :warranty_months)
    %i[side sys_user_id voucher_date price].concat(VOUCHER_KEYS).each do |col|
      remove_column :serial_numbers, col if column_exists?(:serial_numbers, col)
    end
  end

  private

  def add_index_once(table, columns)
    add_index table, columns unless index_exists?(table, columns)
  end
end
