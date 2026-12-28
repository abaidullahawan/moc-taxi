# frozen_string_literal: true

# Everything a database from before the voucher split needs, once imported and
# migrated, for its sales and purchases to show: the screens and reports read sales /
# purchases / sale_orders / purchase_orders, and such a dump has its vouchers
# in purchase_sale_details and orders. In this order:
#
#   1. VoucherSplit::Backfill   vouchers into sales, purchases and their returns
#   2. OrderSplit::Backfill     orders into sale_orders and purchase_orders
#   3. BillAccounts::Backfill   the vouchers' bills onto the Sale / Purchase accounts
#
# Run at the end of every import: Developer Tools > Database Import/Export
# (DbImportJob) and System Settings > Import/Export (BdBackupsController). Not
# a migration, which a deploy would run on every live company. Each step skips
# what is already copied, leaves the legacy rows as they are, and is one
# transaction of its own.
#
# connection: the tenant's. The third step works through models, so
# ApplicationRecord is pointed at the same database for the run.
class LegacyVoucherCopy
  STEPS = [VoucherSplit::Backfill, OrderSplit::Backfill, BillAccounts::Backfill].freeze

  # The steps' counts of whole vouchers and orders (the rest are lines and links).
  COPIED_VOUCHERS = ['sales copied', 'sale_returns copied', 'purchases copied', 'purchase_returns copied'].freeze
  COPIED_ORDERS   = ['sale_orders copied', 'purchase_orders copied'].freeze

  # Runs it on the current connection and says what it did, in a few words for
  # the import History; the full counts and notes go to the Rails log.
  def self.report
    result = new(ApplicationRecord.connection).run
    result.each do |step, r|
      Rails.logger.info("[LegacyVoucherCopy] #{step}: #{r[:counts].reject { |_, n| n.zero? }.inspect} #{r[:notes].join('; ')}")
    end
    vouchers = COPIED_VOUCHERS.sum { |name| result['VoucherSplit'][:counts].fetch(name, 0) }
    orders   = COPIED_ORDERS.sum { |name| result['OrderSplit'][:counts].fetch(name, 0) }
    return 'no old sales or purchases to copy' if (vouchers + orders).zero?

    "#{vouchers} old sales/purchases and #{orders} old orders copied"
  end

  # The same for one database.yml entry ('production_atom'), in a process of its
  # own: `bin/rails runner 'LegacyVoucherCopy.report_for(ARGV.first)' production_atom`.
  # It leaves ApplicationRecord on that entry.
  def self.report_for(env_name)
    ApplicationRecord.establish_connection(env_name.to_sym)
    puts "#{env_name}: #{report}"
  end

  def initialize(connection)
    @conn = connection
  end

  # { 'VoucherSplit' => { counts:, notes: }, ... }
  def run
    on_tenant do
      STEPS.to_h { |step| [step.module_parent_name, step.new(connection: @conn).run] }
    end
  end

  private

  def on_tenant
    previous = ApplicationRecord.connection_db_config
    ApplicationRecord.establish_connection(@conn.pool.db_config)
    forget_columns
    yield
  ensure
    ApplicationRecord.establish_connection(previous) if previous
    forget_columns
  end

  # Models loaded before (for another tenant, or before this tenant's own
  # migrations ran) still hold the columns they saw then.
  def forget_columns
    ApplicationRecord.descendants.each { |model| model.reset_column_information unless model.abstract_class? }
  end
end
