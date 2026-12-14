# Lookup rows every tenant database needs before the demo seeds will run.
#
#   bundle exec rails runner db/demo_seed_baseline.rb
#   (or via db/demo_seed_all.rb, which handles tenant switching)
#
# A freshly migrated tenant DB has the schema but none of the reference data
# db/seeds.rb normally lays down, so Product.item_type_id, Expense.expense_type_id,
# SysUser.user_type_id and Staff.department_id all come out nil and half the
# index/show screens blow up or render empty selects. Everything here is
# find_or_create_by on a natural key, so re-running is a no-op.

puts "== Baseline lookups (#{ApplicationRecord.connection_db_config.database}) =="

def upsert(model, attrs, key)
  model.find_or_create_by!(attrs.slice(*key)) { |r| r.assign_attributes(attrs) }
end

%w[Pakistan United\ Arab\ Emirates Saudi\ Arabia].each_with_index do |title, i|
  upsert(Country, { title: title, code: format('C%02d', i + 1) }, [:title])
end
puts "  countries: #{Country.count}"

['Lahore', 'Karachi', 'Islamabad', 'Rawalpindi', 'Multan', 'Faisalabad', 'Dubai'].each_with_index do |title, i|
  upsert(City, { title: title, code: format('CT%02d', i + 1) }, [:title])
end
puts "  cities: #{City.count}"

[['General', 'GEN'], ['Construction', 'CON'], ['Property', 'PROP']].each do |title, code|
  upsert(ItemType, { title: title, code: code }, [:code])
end
puts "  item_types: #{ItemType.count}"

[['Residential', 'CAT-RES'], ['Commercial', 'CAT-COM'], ['General Goods', 'CAT-GEN']].each do |title, code|
  upsert(ProductCategory, { title: title, code: code }, [:code])
end
if defined?(ProductSubCategory)
  parent = ProductCategory.find_by(code: 'CAT-RES')
  [['Plot', 'SUB-PLOT'], ['House', 'SUB-HOUSE'], ['Apartment', 'SUB-APT']].each do |title, code|
    upsert(ProductSubCategory, { title: title, code: code, product_category_id: parent&.id }, [:code])
  end
end
puts "  product_categories: #{ProductCategory.count}"

['Rent', 'Utilities', 'Fuel & Travel', 'Marketing', 'Office Supplies', 'Repairs & Maintenance'].each_with_index do |title, i|
  upsert(ExpenseType, { title: title, code: format('EXT%02d', i + 1) }, [:title])
end
puts "  expense_types: #{ExpenseType.count}"

[['Normal', 'UT-NORM', 0], ['Premium', 'UT-PREM', 5], ['Dealer', 'UT-DEAL', 10]].each do |title, code, disc|
  upsert(UserType, { title: title, code: code, discount_by_percentage: disc }, [:code])
end
puts "  user_types: #{UserType.count}"

# demo_seed.rb's salary/daily-book screens and the dashboard's pathair/khakar
# charts filter on department_id 1..4, so the four seeds.rb departments matter.
[['D1', 'Sales'], ['D2', 'Operations'], ['D3', 'Accounts'], ['D4', 'Field Staff']].each do |code, title|
  upsert(Department, { code: code, title: title, active: true }, [:code])
end
puts "  departments: #{Department.count}"

[['Company Cash', nil], ['Bank - Meezan', 'Meezan Bank'], ['Bank - HBL', 'Habib Bank']].each_with_index do |(title, bank), i|
  upsert(Account, { title: title, bank_name: bank, default_account: i.zero? }, [:title])
end
puts "  accounts: #{Account.count}"

['Walk In', 'Corporate', 'Online', 'Reference'].each_with_index do |title, i|
  upsert(UserGroup, { title: title, code: format('UG%02d', i + 1) }, [:title])
end
puts "  user_groups: #{UserGroup.count}"
