# One-shot demo data loader for a tenant database.
#
#   TENANT=batha_munshion bundle exec rails runner db/demo_seed_all.rb
#   bundle exec rails runner db/demo_seed_all.rb          # default development DB
#
# TENANT is the `company_type` on the super admin you log in as - the same value
# ApplicationRecord.connection_config_name_for_request turns into
# "#{Rails.env}_#{company_type}" (see app/models/application_record.rb). Setting
# it here reproduces exactly what a request does, which matters: models that call
# establish_connection themselves (User, UserPermission, UserAbility) stay on the
# central database, so leads/follow-ups get assigned to user ids that really
# resolve at runtime. Running with RAILS_ENV=development_<tenant> instead would
# move User into the empty tenant `users` table and break those assignments.
#
# Loads, in dependency order:
#   demo_seed_baseline.rb  lookups (countries, item types, departments, accounts)
#   demo_seed.rb           products, customers, staff, 2.5 years of sales/purchases
#   demo_seed_extra.rb     items, bill line items, expenses, salaries, orders
#   demo_seed_crm.rb       CRM clients, leads, follow-ups, notes, calls, campaigns
#
# Every block is idempotent, so re-running only fills what is missing.

tenant = ENV['TENANT'].presence
if tenant
  RequestStore.store[:company_type] = tenant
  ApplicationRecord.set_connection
end

db = ApplicationRecord.connection_db_config.database
puts "Seeding #{db} (tenant: #{tenant || 'none'}, users from #{User.connection_db_config.database})"

if PosSetting.first.nil?
  abort "No PosSetting in #{db}. Create one first - the seeds read its extra_settings for CRM vocabulary."
end

%w[demo_seed_baseline demo_seed demo_seed_extra demo_seed_crm].each do |file|
  puts "\n#{'=' * 70}\n#{file}.rb\n#{'=' * 70}"
  load Rails.root.join('db', "#{file}.rb")
end

puts "\n#{'=' * 70}"
puts "Seeded #{db}."
