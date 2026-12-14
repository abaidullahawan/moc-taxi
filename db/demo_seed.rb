# Demo data for the redesigned dashboard. Run with:
#   bundle exec rails runner <path>/demo_seed.rb
# Rows are tagged DEMO (comment/code prefix) so they can be removed later.

rng = Random.new(42)
now = Time.current
today = Date.current

def bulk_insert(model, rows)
  return 0 if rows.empty?
  cols = model.column_names.map(&:to_sym)
  keys = (rows.flat_map(&:keys).uniq & cols) | %i[created_at updated_at]
  normalized = rows.map do |r|
    base = keys.index_with { nil }
    base.merge(r.slice(*keys))
        .tap { |h| h[:created_at] ||= Time.current; h[:updated_at] ||= h[:created_at] }
  end
  model.insert_all(normalized)
  normalized.size
end

puts "== Products =="
if Product.where("code LIKE 'DEMO-%'").none?
  item_type_id = if defined?(ItemType) && ItemType.table_exists?
    (ItemType.find_by(title: 'General') || ItemType.create!(title: 'General')).id rescue nil
  end
  product_names = [
    ['Basmati Rice 25kg', 3200, 3650], ['Cooking Oil 5L', 2100, 2400],
    ['Sugar 50kg', 7400, 8100], ['Wheat Flour 20kg', 1850, 2100],
    ['Black Tea 950g', 1150, 1350], ['Powdered Milk 900g', 1490, 1700],
    ['Dishwash Liquid 1L', 320, 420], ['Detergent 3kg', 890, 1050],
    ['Green Lentils 5kg', 1200, 1420], ['Chickpeas 5kg', 1350, 1580],
    ['Red Chilli 1kg', 640, 780], ['Salt 800g', 45, 60]
  ]
  rows = product_names.each_with_index.map do |(title, cost, sale), i|
    stock = [220, 140, 95, 60, 38, 25, 190, 12, 8, 74, 5, 300][i]
    { code: format('DEMO-%03d', i + 1), title: "#{title}", item_type_id: item_type_id,
      cost: cost, sale: sale, stock: stock, minimum: 20, optimal: 120, maximum: 400,
      comment: 'DEMO' }
  end
  puts "  inserted #{bulk_insert(Product, rows)}"
else
  puts '  already present, skipping'
end

puts "== SysUsers (customers & suppliers) =="
if SysUser.where("code LIKE 'DEMO-%'").none?
  people = [
    ['Ahmed Traders',   'Customer', -145_000], ['Bilal & Sons',   'Customer', -62_500],
    ['City Mart',       'Customer', -18_900],  ['Karachi Foods',  'Supplier', 210_000],
    ['Punjab Supplies', 'Supplier', 88_400],   ['Metro Wholesale','Both',     36_000]
  ]
  rows = people.each_with_index.map do |(name, group, balance), i|
    { code: "DEMO-SU#{i + 1}", name: name, user_group: group, balance: balance,
      status: 'Active', opening_balance: 0 }
  end
  puts "  inserted #{bulk_insert(SysUser, rows)}"
else
  puts '  already present, skipping'
end

puts "== Staff =="
if Staff.where("code LIKE 'DEMO-%'").none?
  staff = [['Imran Khan', 45_000], ['Sana Iqbal', 38_000], ['Rashid Ali', 32_000], ['Nadia Hussain', 52_000]]
  rows = staff.each_with_index.map do |(name, salary), i|
    { code: "DEMO-ST#{i + 1}", name: name, monthly_salary: salary, staff_type: 'permanent' }
  end
  puts "  inserted #{bulk_insert(Staff, rows)}"
else
  puts '  already present, skipping'
end

demo_sys_user_ids = SysUser.where("code LIKE 'DEMO-%'").pluck(:id)
demo_staff_ids = Staff.where("code LIKE 'DEMO-%'").pluck(:id)

puts "== Sales & Purchases (last 90 days + 2 prior years) =="
if PurchaseSaleDetail.where(comment: 'DEMO').none?
  rows = []
  bill_no = 1
  # Daily rhythm for the last 90 days: gentle upward trend, busier weekends
  (0..89).each do |ago|
    date = today - ago
    trend = 1.25 - ago * 0.003
    weekend = [6, 0].include?(date.wday) ? 1.35 : 1.0
    rng.rand(2..4).times do
      amount = (rng.rand(6_000..48_000) * trend * weekend).round(-2)
      rows << { transaction_type: 'Sale', total_bill: amount, amount: amount,
                sys_user_id: demo_sys_user_ids.sample(random: rng), comment: 'DEMO',
                bill_no: "DS-#{bill_no += 1}",
                created_at: date.to_time + rng.rand(9..20).hours + rng.rand(0..59).minutes }
    end
    rng.rand(0..2).times do
      amount = (rng.rand(15_000..90_000) * trend).round(-2)
      rows << { transaction_type: 'Purchase', total_bill: amount, amount: amount,
                sys_user_id: demo_sys_user_ids.sample(random: rng), comment: 'DEMO',
                bill_no: "DP-#{bill_no += 1}",
                created_at: date.to_time + rng.rand(9..18).hours + rng.rand(0..59).minutes }
    end
  end
  # Monthly history for yearly charts (previous 2 years)
  (1..2).each do |years_ago|
    year = today.year - years_ago
    (1..12).each do |month|
      base = 750_000 - years_ago * 180_000 + month * 12_000
      rows << { transaction_type: 'Sale', total_bill: base, amount: base, comment: 'DEMO',
                bill_no: "DS-#{bill_no += 1}", sys_user_id: demo_sys_user_ids.sample(random: rng),
                created_at: Time.zone.local(year, month, 15, 12) }
      rows << { transaction_type: 'Purchase', total_bill: (base * 0.62).round, amount: (base * 0.62).round,
                comment: 'DEMO', bill_no: "DP-#{bill_no += 1}", sys_user_id: demo_sys_user_ids.sample(random: rng),
                created_at: Time.zone.local(year, month, 16, 12) }
    end
  end
  puts "  inserted #{bulk_insert(PurchaseSaleDetail, rows)}"
else
  puts '  already present, skipping'
end

puts "== Expenses =="
if ExpenseEntry.where(comment: 'DEMO').none?
  rows = []
  (0..89).each do |ago|
    date = today - ago
    rng.rand(1..3).times do
      rows << { amount: rng.rand(800..9_500), comment: 'DEMO',
                created_at: date.to_time + rng.rand(10..19).hours }
    end
  end
  (1..2).each do |years_ago|
    year = today.year - years_ago
    (1..12).each do |month|
      rows << { amount: rng.rand(60_000..140_000), comment: 'DEMO',
                created_at: Time.zone.local(year, month, 20, 12) }
    end
  end
  puts "  inserted #{bulk_insert(ExpenseEntry, rows)}"
else
  puts '  already present, skipping'
end

puts "== Salaries =="
if defined?(Salary) && Salary.table_exists? && Salary.where(comment: 'DEMO').none?
  rows = []
  salary_cols = Salary.column_names
  (0..8).each do |months_ago|
    pay_date = (today << months_ago).change(day: 5) rescue (today - months_ago * 30)
    demo_staff_ids.each do |sid|
      r = { paid_salary: rng.rand(30_000..52_000), advance: [0, 0, 5_000].sample(random: rng),
            comment: 'DEMO', created_at: pay_date.to_time + 11.hours }
      r[:staff_id] = sid if salary_cols.include?('staff_id')
      rows << r
    end
  end
  puts "  inserted #{bulk_insert(Salary, rows)}"
else
  puts '  skipping (missing model or already present)'
end

puts "== Ledger entries for today's Paid/Received strip =="
if LedgerBook.where(comment: 'DEMO').none?
  customer_ids = SysUser.where("code LIKE 'DEMO-%'").where(user_group: 'Customer').pluck(:id)
  supplier_ids = SysUser.where("code LIKE 'DEMO-%'").where(user_group: 'Supplier').pluck(:id)
  rows = []
  customer_ids.each do |id|
    rows << { sys_user_id: id, credit: rng.rand(8_000..40_000), debit: 0, comment: 'DEMO',
              created_at: now.change(hour: 11) }
  end
  supplier_ids.each do |id|
    rows << { sys_user_id: id, credit: 0, debit: rng.rand(15_000..60_000), comment: 'DEMO',
              created_at: now.change(hour: 12) }
  end
  puts "  inserted #{bulk_insert(LedgerBook, rows)}"
else
  puts '  already present, skipping'
end

puts "== Pending confirmable payments =="
if Payment.where(comment: 'DEMO').none?
  rows = 3.times.map do |i|
    { amount: rng.rand(5_000..25_000), confirmable: nil, comment: 'DEMO',
      created_at: now - i.hours }
  end
  puts "  inserted #{bulk_insert(Payment, rows)}"
else
  puts '  already present, skipping'
end

puts "\nDone. Sale today: #{PurchaseSaleDetail.where(transaction_type: 'Sale', created_at: Time.current.all_day).sum(:total_bill).to_i}"
puts "Products: #{Product.count}, SysUsers: #{SysUser.count}, Staff: #{Staff.count}"
puts "PSD rows: #{PurchaseSaleDetail.count}, Expenses: #{ExpenseEntry.count}"
