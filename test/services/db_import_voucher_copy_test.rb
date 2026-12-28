# frozen_string_literal: true

require 'test_helper'
require 'minitest/mock'

# An imported dump from before the voucher split has its sales and purchases
# only in purchase_sale_details / orders. DbImportJob ends by copying them into
# the tables the app reads (LegacyVoucherCopy), so they do not show as 0.
#
# The dump, drop, load and migrate steps are stubbed; the rows stand in for a
# database that has just been loaded.
class DbImportVoucherCopyTest < ActiveSupport::TestCase
  PARTY = 990_005
  SALE = 990_071
  PURCHASE = 990_072

  setup do
    insert('sys_users', id: PARTY, name: 'Party', user_group: 1)
    insert('purchase_sale_details', id: SALE, sys_user_id: PARTY, transaction_type: 1, total_bill: 5000, amount: 2000)
    insert('purchase_sale_items', id: 990_081, purchase_sale_detail_id: SALE, quantity: 10, total_sale_price: 5000)
    insert('purchase_sale_details', id: PURCHASE, sys_user_id: PARTY, transaction_type: 0, total_bill: 3000, amount: 0)
    insert('ledger_books', id: 990_091, sys_user_id: PARTY, purchase_sale_detail_id: SALE, debit: 5000, credit: 2000)
    insert('payments', id: 990_095, paymentable_type: 'PurchaseSaleDetail', paymentable_id: SALE, credit: 2000)
    insert('orders', id: 990_061, sys_user_id: PARTY, transaction_type: 1, total_bill: 900)
    @history = []
  end

  test 'an import copies the old sales, purchases and orders' do
    import

    sale = Sale.find_by!(legacy_psd_id: SALE)
    assert_equal ['Sale', 5000, 2000], [sale.kind, sale.total_bill.to_i, sale.amount.to_i]
    assert_equal [10], sale.sale_items.map { |line| line.quantity.to_i }
    assert_equal 3000, Purchase.find_by!(legacy_psd_id: PURCHASE).total_bill.to_i
    assert SaleOrder.exists?(990_061)
    assert_equal sale.id, LedgerBook.find(990_091).sale_id
    assert_equal ['Sale', sale.id], Payment.where(id: 990_095).pick(:paymentable_type, :paymentable_id)
    assert Payment.exists?(paymentable_type: 'Sale', paymentable_id: sale.id, account_id: Account::BILL_ACCOUNT_IDS)
    assert_match(/old sales\/purchases and \d+ old orders copied/, imported)
  end

  test 'importing a dump that is already copied adds nothing' do
    import
    counts = -> { [Sale, Purchase, SaleItem, SaleOrder, Payment].map(&:count) }
    before = counts.call
    @history.clear
    import

    assert_equal before, counts.call
    assert_match(/no old sales or purchases to copy/, imported)
  end

  test 'a failed copy is logged and does not make it a failed import' do
    LegacyVoucherCopy.stub(:report, -> { raise ActiveRecord::StatementInvalid, 'boom' }) { import }

    assert_match(/NOT copied/, imported)
    failed = @history.select { |entry| entry[:status] == 'failed' }.map { |entry| entry[:detail] }
    assert_equal 1, failed.size
    assert_match(/Old sales and purchases not copied: StatementInvalid: boom/, failed.first)
    assert_no_match(/half loaded/, failed.first)
  end

  private

  def conn = ApplicationRecord.connection

  def imported
    @history.find { |entry| entry[:status] == 'restored' }.fetch(:detail)
  end

  def import
    file = Rails.root.join('tmp', "import_test_#{SecureRandom.hex(4)}.sql").to_s
    File.write(file, '-- dump')
    job = DbImportJob.new
    job.define_singleton_method(:lock!) { |_| true }
    job.define_singleton_method(:unlock!) { |_| nil }
    job.define_singleton_method(:resolve) { |_| file }
    job.define_singleton_method(:drop_everything) { |_| 3 }
    job.define_singleton_method(:load_dump) { |*| nil }
    job.define_singleton_method(:migrate) { |_| '0 migrations run' }
    job.define_singleton_method(:on_tenant) { |_, &block| block.call }

    DatabaseTransfer.stub(:config_for, {}) do
      DatabaseTransfer.stub(:check_dump!, nil) do
        ApplicationRecord.stub(:dump_database!, file) do
          BackupLog.stub(:record, ->(**entry) { @history << entry }) { job.perform('shop', { 'name' => 'old.sql' }) }
        end
      end
    end
  ensure
    FileUtils.rm_f(file)
  end

  def insert(table, attrs)
    now = Time.current.to_fs(:db)
    attrs = attrs.merge(created_at: now, updated_at: now)
    conn.execute("INSERT INTO #{table} (#{attrs.keys.join(', ')}) VALUES (#{attrs.values.map { |v| conn.quote(v) }.join(', ')})")
  end
end
