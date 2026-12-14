# Supplement to db/demo_seed.rb.
#
#   bundle exec rails runner db/demo_seed_extra.rb
#
# demo_seed.rb was written for the redesigned dashboard, so it only creates the
# *headers* it needs for charts: 412 purchase_sale_details with totals but no
# line items, expense_entries with no parent Expense, and no items/investments/
# orders at all. That is enough to draw graphs but not enough to open a bill,
# exercise stock movement, or test the item-level screens.
#
# This fills those gaps so the POS flows are actually walkable. Everything is
# tagged DEMO (comment column, or a DEMO-* code) exactly like demo_seed.rb, so
# both can be removed together. Re-running is safe: each block is skipped when
# its rows already exist.

rng   = Random.new(4242)
today = Date.current

def bulk_insert(model, rows)
  return 0 if rows.empty?
  cols = model.column_names.map(&:to_sym)
  keys = (rows.flat_map(&:keys).uniq & cols) | %i[created_at updated_at]
  normalized = rows.map do |r|
    keys.index_with { nil }
        .merge(r.slice(*keys))
        .tap { |h| h[:created_at] ||= Time.current; h[:updated_at] ||= h[:created_at] }
  end
  model.insert_all(normalized)
  normalized.size
end

# --------------------------------------------------------------------- Items
# Products and Items are separate catalogues here; the item screens and the
# item_id side of purchase_sale_items were both empty.
puts '== Items =='
if Item.where("code LIKE 'DEMO-%'").none?
  item_type_id = ItemType.first&.id
  items = [
    ['Cement Bag 50kg', 1150, 1320], ['Steel Bar 12mm', 2450, 2780],
    ['Sand (cft)', 85, 110],         ['Crush (cft)', 95, 125],
    ['Paint 4L', 2200, 2650],        ['Bricks (1000)', 14_500, 16_800],
    ['PVC Pipe 4in', 780, 940],      ['Wire Roll 90m', 3100, 3600]
  ]
  rows = items.each_with_index.map do |(title, cost, sale), i|
    { code: format('DEMO-IT%02d', i + 1), title: title, item_type_id: item_type_id,
      cost: cost, sale: sale, stock: rng.rand(40..400), minimum: 20, optimal: 150,
      maximun: 500, status: 'Active', quantity_type: 'Piece', comment: 'DEMO' }
  end
  puts "  inserted #{bulk_insert(Item, rows)}"
else
  puts '  already present, skipping'
end

demo_product_ids = Product.where("code LIKE 'DEMO-%'").pluck(:id, :cost, :sale)
demo_item_ids    = Item.where("code LIKE 'DEMO-%'").pluck(:id, :cost, :sale)
demo_staff_ids   = Staff.where("code LIKE 'DEMO-%'").pluck(:id)

# ------------------------------------------------- Purchase / sale line items
# The headers already carry a total_bill. Rather than invent unrelated numbers,
# split each header's total across 1-4 lines so the bill footer and its rows
# agree - otherwise every bill screen shows a total with nothing under it.
puts '== Purchase/Sale line items =='
if PurchaseSaleItem.where(comment: 'DEMO').none?
  rows = []
  PurchaseSaleDetail.where(comment: 'DEMO')
                    .pluck(:id, :transaction_type, :total_bill, :created_at)
                    .each do |psd_id, type, total, created|
    total = total.to_f
    next if total <= 0

    line_count = rng.rand(1..4)
    # Random split of the header total that still sums back to it exactly.
    cuts   = Array.new(line_count - 1) { rng.rand(15..85) }.sort
    bounds = ([0] + cuts + [100]).each_cons(2).map { |a, b| (b - a) / 100.0 }
    bounds = [1.0] if line_count == 1

    bounds.each do |share|
      line_total = (total * share).round(2)
      next if line_total <= 0

      use_item = demo_item_ids.any? && rng.rand < 0.4
      ref      = use_item ? demo_item_ids.sample(random: rng) : demo_product_ids.sample(random: rng)
      unit     = (use_item ? ref[2] : ref[2]).to_f
      unit     = 100.0 if unit <= 0
      qty      = [(line_total / unit).round(2), 0.5].max
      cost     = (use_item ? ref[1] : ref[1]).to_f

      rows << { purchase_sale_detail_id: psd_id,
                product_id: use_item ? nil : ref[0],
                item_id:    use_item ? ref[0] : nil,
                quantity: qty,
                cost_price: cost, sale_price: unit,
                total_cost_price: (cost * qty).round(2),
                total_sale_price: line_total,
                transaction_type: type,
                comment: 'DEMO', created_at: created }
    end
  end
  puts "  inserted #{bulk_insert(PurchaseSaleItem, rows)}"
else
  puts '  already present, skipping'
end

# ------------------------------------------------------------------- Expenses
# demo_seed.rb created 200 expense_entries but no parent Expense rows, so the
# expense index had nothing to list.
puts '== Expenses (parents) =='
if Expense.where(comment: 'DEMO').none?
  et_id      = ExpenseType.first&.id
  account_id = Account.where('id > 0').first&.id
  rows = (0..59).map do |i|
    date = today - rng.rand(0..89)
    amt  = rng.rand(2_500..45_000)
    { code: format('DEMO-EXP%03d', i + 1), expense: amt, debit: amt, credit: 0,
      expense_type_id: et_id, account_id: account_id, comment: 'DEMO',
      created_at: date.to_time + rng.rand(9..18).hours }
  end
  puts "  inserted #{bulk_insert(Expense, rows)}"
else
  puts '  already present, skipping'
end

# ------------------------------------------------------------- Salary details
# Salary headers exist (36 rows); the per-staff detail lines the salary screens
# read were empty.
puts '== Salary details =='
if SalaryDetail.where(comment: 'DEMO').none? && demo_staff_ids.any?
  rows = []
  (0..8).each do |months_ago|
    pay_date = (today << months_ago).change(day: 5)
    demo_staff_ids.each do |sid|
      qty  = rng.rand(20..30)
      rate = rng.rand(1_200..2_100)
      rows << { staff_id: sid, quantity: qty, wage_rate: rate, amount: qty * rate,
                remarks: 'Monthly wage', comment: 'DEMO',
                created_at: pay_date.to_time + 11.hours }
    end
  end
  puts "  inserted #{bulk_insert(SalaryDetail, rows)}"
else
  puts '  skipping (already present or no demo staff)'
end

# ---------------------------------------------------------------- Investments
puts '== Investments =='
if Investment.where(comment: 'DEMO').none?
  account_id = Account.where('id > 0').first&.id
  rows = (0..11).map do |i|
    date  = today - rng.rand(0..300)
    debit = [0, rng.rand(50_000..400_000)].sample(random: rng)
    { code: format('DEMO-INV%02d', i + 1), account_id: account_id,
      debit: debit, credit: debit.zero? ? rng.rand(50_000..300_000) : 0,
      comment: 'DEMO', created_at: date.to_time + 12.hours }
  end
  puts "  inserted #{bulk_insert(Investment, rows)}"
else
  puts '  already present, skipping'
end

# --------------------------------------------------------- Orders + line items
puts '== Orders =='
if Order.where(comment: 'DEMO').none?
  sys_user_ids = SysUser.where("code LIKE 'DEMO-%'").pluck(:id)
  account_id   = Account.where('id > 0').first&.id
  rows = (0..29).map do |i|
    date = today - rng.rand(0..60)
    amt  = rng.rand(8_000..120_000)
    { form_no: "DEMO-ORD#{i + 1}", code: format('DEMO-ORD%03d', i + 1),
      sys_user_id: sys_user_ids.sample(random: rng), account_id: account_id,
      transaction_type: %w[Sale Purchase].sample(random: rng),
      total_bill: amt, amount: amt, status: 'Order', comment: 'DEMO',
      created_at: date.to_time + rng.rand(9..18).hours }
  end
  n = bulk_insert(Order, rows)
  puts "  inserted #{n}"

  item_rows = []
  Order.where(comment: 'DEMO').pluck(:id, :transaction_type, :total_bill, :created_at)
       .each do |oid, type, total, created|
    total = total.to_f
    next if total <= 0 || demo_product_ids.empty?

    lines = rng.rand(1..3)
    share = (total / lines).round(2)
    lines.times do
      ref  = demo_product_ids.sample(random: rng)
      unit = ref[2].to_f
      unit = 100.0 if unit <= 0
      qty  = [(share / unit).round(2), 0.5].max
      item_rows << { order_id: oid, product_id: ref[0], quantity: qty,
                     cost_price: ref[1].to_f, sale_price: unit,
                     total_cost_price: (ref[1].to_f * qty).round(2),
                     total_sale_price: share, transaction_type: type,
                     comment: 'DEMO', created_at: created }
    end
  end
  puts "  order items inserted #{bulk_insert(OrderItem, item_rows)}"
else
  puts '  already present, skipping'
end

# ------------------------------------------------------- SysUser backfills
# app/views/sys_users/show.html.erb line 27 calls `@sys_user.user_type.title`
# with no nil guard, so any SysUser without a user_type 500s on its show page.
# demo_seed.rb never set one - and neither had 5 of the pre-existing rows, so
# that page was already broken for them. Point every unset row at the default
# UserType rather than leaving half the customer list unopenable.
puts '== Backfill SysUser.user_type_id =='
default_user_type = UserType.first || UserType.create!(title: 'Normal')
missing = SysUser.where(user_type_id: nil)
puts "  updated #{missing.update_all(user_type_id: default_user_type.id, updated_at: Time.current)}"

puts
puts 'Done.'
puts "Items: #{Item.count}  PurchaseSaleItems: #{PurchaseSaleItem.count}  Expenses: #{Expense.count}"
puts "SalaryDetails: #{SalaryDetail.count}  Investments: #{Investment.count}  Orders: #{Order.count}  OrderItems: #{OrderItem.count}"
