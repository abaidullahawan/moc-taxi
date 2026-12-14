# The Sale (-1) and Purchase (-2) accounts: every sale-side voucher books its
# bill to Sale and every purchase-side one to Purchase, as the other side of the
# party's ledger row (VoucherHeader#sync_bill_payment!). See Account::BILL_ACCOUNTS.
#
# Written straight to the table: Account's after_create posts an opening
# balance payment, which these must not have. A row already holding one of the
# ids is left alone. Account.bill_account! adds them later on a tenant built
# from schema.rb, which runs no migrations.
#
# Each step is guarded on its own: tenant schemas differ, and MySQL does not
# roll DDL back, so a half-applied run has to be able to finish on a retry.
class SeedSaleAndPurchaseBillAccounts < ActiveRecord::Migration[7.1]
  ACCOUNTS = { -1 => %w[Sale ACC-SALE], -2 => %w[Purchase ACC-PURCHASE] }.freeze

  class MigrationAccount < ActiveRecord::Base
    self.table_name = 'accounts'
  end

  def up
    return unless table_exists?(:accounts)

    MigrationAccount.reset_column_information
    now = Time.current
    ACCOUNTS.each do |id, (title, code)|
      next if MigrationAccount.exists?(id: id)

      attrs = { id: id, title: title, created_at: now, updated_at: now }
      attrs[:code] = code if column_exists?(:accounts, :code)
      attrs[:amount] = 0 if column_exists?(:accounts, :amount)
      MigrationAccount.insert(attrs)
    end
  end

  # The rows stay: payments may point at them.
  def down; end
end
