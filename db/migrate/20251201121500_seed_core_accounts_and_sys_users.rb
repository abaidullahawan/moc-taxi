class SeedCoreAccountsAndSysUsers < ActiveRecord::Migration[6.1]
  # ACCOUNT_SEEDS = [
  #   { id: -1000, name: 'Assets' },
  #   { id: -2000, name: 'Liabilities' },
  #   { id: -3000, name: 'Equity' },
  #   { id: -4000, name: 'Revenue' },
  #   { id: -5000, name: 'Expenses' }
  # ].freeze

  # class MigrationAccount < ActiveRecord::Base
  #   self.table_name = 'accounts'
  # end

  # class MigrationSysUser < ActiveRecord::Base
  #   self.table_name = 'sys_users'
  # end

  # def up
  #   now = Time.current

  #   ACCOUNT_SEEDS.each do |seed|
  #     account = MigrationAccount.find_or_initialize_by(id: seed[:id])
  #     account.assign_attributes(
  #       title: seed[:name],
  #       code: "ACC-#{seed[:name].parameterize.upcase}",
  #       created_at: now,
  #       updated_at: now
  #     )
  #     account.save!(validate: false)
  #   end

  #   ACCOUNT_SEEDS.each do |seed|
  #     sys_user = MigrationSysUser.find_or_initialize_by(id: seed[:id])
  #     sys_user.assign_attributes(
  #       name: seed[:name],
  #       code: "SYS-#{seed[:name].parameterize.upcase}",
  #       status: 1,
  #       created_at: now,
  #       updated_at: now
  #     )
  #     sys_user.save!(validate: false)
  #   end
  # end

  # def down
  #   ids = ACCOUNT_SEEDS.map { |seed| seed[:id] }
  #   MigrationAccount.where(id: ids).delete_all
  #   MigrationSysUser.where(id: ids).delete_all
  # end
end

