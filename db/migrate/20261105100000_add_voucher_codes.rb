# Voucher codes, "SI-0001" (PosSetting#voucher_prefixes, VoucherCode):
#
#   pos_settings.voucher_prefixes  the prefix set for each document
#   voucher_code_counters          the last number issued for each document
#   <voucher table>.code           the code; the two order tables already have
#                                  the column, never written until now
#
# code takes no unique index. The counters keep numbers from repeating, and a
# prefix moved from one Damage / Settlement side to the other could still meet
# a number the first side used, in the one table they share. That is a reason
# to look twice at a code, not to refuse a sale at the till.
#
# Tenant database tables, and tenant schemas differ: every step is guarded on
# its own, as EnsureParentIdOnExpenseTypes is.
class AddVoucherCodes < ActiveRecord::Migration[7.1]
  NEW_CODE_TABLES   = %i[sales purchases sale_returns purchase_returns settlements].freeze
  ORDER_CODE_TABLES = %i[sale_orders purchase_orders].freeze

  def up
    unless table_exists?(:voucher_code_counters)
      create_table :voucher_code_counters, charset: 'utf8mb4', collation: 'utf8mb4_unicode_ci' do |t|
        t.string :document, null: false
        t.integer :last_number, null: false, default: 0
      end
    end
    add_index :voucher_code_counters, :document, unique: true unless index_exists?(:voucher_code_counters, :document)

    if table_exists?(:pos_settings) && !column_exists?(:pos_settings, :voucher_prefixes)
      add_column :pos_settings, :voucher_prefixes, :json
    end

    (NEW_CODE_TABLES + ORDER_CODE_TABLES).each do |table|
      next unless table_exists?(table)

      add_column table, :code, :string unless column_exists?(table, :code)
      add_index table, :code unless index_exists?(table, :code)
    end
  end

  def down
    (NEW_CODE_TABLES + ORDER_CODE_TABLES).each do |table|
      next unless table_exists?(table)

      remove_index table, :code if index_exists?(table, :code)
      remove_column table, :code if NEW_CODE_TABLES.include?(table) && column_exists?(table, :code)
    end
    remove_column :pos_settings, :voucher_prefixes if column_exists?(:pos_settings, :voucher_prefixes)
    drop_table :voucher_code_counters if table_exists?(:voucher_code_counters)
  end
end
