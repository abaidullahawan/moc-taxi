module DailyBooksHelper
  def product_quantity_function(daily_book)
    product_quantities = DailyBook.joins(salary_details: :salary_detail_product_quantities).where(id: daily_book).group('salary_detail_product_quantities.product_id').sum('salary_detail_product_quantities.quantity')
  end
  def product_quantity_all_function(date_to,date_from)
    product_quantities = DailyBook.joins(salary_details: :salary_detail_product_quantities).where(created_at: date_to.to_date.beginning_of_day..date_from.to_date.end_of_day).group('salary_detail_product_quantities.product_id').sum('salary_detail_product_quantities.quantity')
  end

  # --- index aggregates ------------------------------------------------------
  #
  # The three daily-book lists (Pathair, Khakar, Nakasi) used to call a
  # DailyBook#salary_details_* method per cell — each one a pluck over the
  # book's details — so a page of 25 books ran ~200 queries to draw one table.
  # These answer the same questions for a whole page, or a whole filtered set,
  # in one grouped query each.

  # { book_id => { column => sum } } for the given salary_details columns.
  # Columns are code-supplied names, never user input.
  def daily_book_sums(book_ids, columns)
    ids = Array(book_ids)
    return {} if ids.empty?

    selects = columns.map { |c| Arel.sql("COALESCE(SUM(salary_details.#{c}), 0)") }
    SalaryDetail.where(daily_book_id: ids).group(:daily_book_id)
                .pluck(:daily_book_id, *selects)
                .to_h { |id, *vals| [id, columns.zip(vals.map(&:to_f)).to_h] }
  end

  # { book_id => { key => sum } }, splitting one column by another
  # (raw_product_id for bricks vs tiles, transaction_location for where
  # Khakar set the load down).
  def daily_book_split(book_ids, by, column)
    ids = Array(book_ids)
    return {} if ids.empty?

    SalaryDetail.where(daily_book_id: ids).group(:daily_book_id, by).sum(column)
                .each_with_object(Hash.new { |h, k| h[k] = Hash.new(0.0) }) do |((id, key), sum), acc|
      acc[id][key] += sum.to_f
    end
  end

  # Whole-set totals for the stat tiles: every book the filter matches, not
  # just the page on screen. `relation` is the ransack result.
  def daily_book_set_sums(relation, columns)
    ids = relation.unscope(:order).select(:id)
    selects = columns.map { |c| Arel.sql("COALESCE(SUM(salary_details.#{c}), 0)") }
    vals = SalaryDetail.where(daily_book_id: ids).pick(*selects)
    columns.zip(Array(vals).map(&:to_f)).to_h
  end

  # Graded Nakasi output per book: { book_id => { product_id => qty } }.
  def nakasi_grades_by_book(book_ids)
    ids = Array(book_ids)
    return {} if ids.empty?

    SalaryDetailProductQuantity.joins(:salary_detail)
                               .where(salary_details: { daily_book_id: ids })
                               .group('salary_details.daily_book_id', :product_id).sum(:quantity)
                               .each_with_object(Hash.new { |h, k| h[k] = {} }) do |((id, pid), qty), acc|
      acc[id][pid] = qty.to_f
    end
  end

  # --- production report ----------------------------------------------------
  #
  # Everything daily_books#production_report and #total_production_report
  # show, stage by stage, as per-day rows plus period totals. Built from the
  # same book sets the controller selects (Pathair by book_date, Khakar by
  # created_at) with grouped queries, rolled up to days in Ruby so the day a
  # book lands on follows the app time zone rather than the database's.
  #
  # Nakasi: the old report read ProductionCycle rows with status "nakasi",
  # which have no entry screen, so it showed nothing for the unloading the
  # Nakasi daily books actually record. Those books are read here instead
  # (created_at window, as the Nakasi list filters). Cycles are reported on
  # their own, and only when the tenant has any.
  def production_report_data(pathair_books, khakar_books, from, to)
    depts  = Department.order(:id).limit(3).pluck(:id)
    window = from.to_date.beginning_of_day..to.to_date.end_of_day

    pathair = production_stage_days(pathair_books, :book_date,
                                    %w[quantity extra pather_remaning_quanity amount raw_quantity],
                                    split_by: :raw_product_id, split_col: :quantity)

    khakar_ids = khakar_books.unscope(:order).pluck(:id)
    khakar = production_stage_days(khakar_books, :created_at,
                                   %w[khakar_quanity khakar_remaning khakar_wast amount khakar_credit],
                                   split_by: :raw_product_id, split_col: :khakar_remaning)
    names   = SalaryDetail.transaction_locations.invert
    dest    = daily_book_split(khakar_ids, :transaction_location, :khakar_remaning)
    source  = daily_book_split(khakar_ids, Arel.sql('salary_details.staff_pathera_id IS NULL'), :khakar_quanity)
    book_day = khakar_books.unscope(:order).pluck(:id, :created_at).to_h { |id, t| [id, t&.to_date] }
    extra = Hash.new { |h, k| h[k] = Hash.new(0.0) }
    dest.each { |id, by| by.each { |loc, q| extra[book_day[id]]["to_#{names[loc] || loc}"] += q } }
    source.each { |id, by| by.each { |yard, q| extra[book_day[id]][[1, true].include?(yard) ? 'from_yard' : 'from_pathair'] += q } }
    khakar[:days].each { |d| d.merge!(extra[d[:date]]) }
    %w[to_bhari to_stock to_chapa from_yard from_pathair].each do |k|
      khakar[:totals][k] = khakar[:days].sum { |d| d[k].to_f }
    end

    nakasi_books = depts[2] ? DailyBook.where(department_id: depts[2], created_at: window) : DailyBook.none
    nakasi = production_stage_days(nakasi_books, :created_at, %w[quantity amount])
    nakasi_day = nakasi_books.pluck(:id, :created_at, :brick_rohra, :tile_rohra)
    grades = nakasi_grades_by_book(nakasi_day.map(&:first))
    rohra = Hash.new(0)
    per_grade = Hash.new { |h, k| h[k] = Hash.new(0.0) }
    nakasi_day.each do |id, t, br, tr|
      day = t&.to_date
      rohra[day] += br.to_i + tr.to_i
      grades[id]&.each { |pid, q| per_grade[day][pid] += q }
    end
    nakasi[:days].each { |d| d[:grades] = per_grade[d[:date]]; d['rohra'] = rohra[d[:date]] }
    nakasi[:totals]['rohra'] = rohra.values.sum
    nakasi[:grade_totals] = nakasi[:days].each_with_object(Hash.new(0.0)) { |d, acc| d[:grades].each { |pid, q| acc[pid] += q } }
    nakasi[:grade_titles] = Product.with_deleted.where(id: nakasi[:grade_totals].keys).pluck(:id, :title).to_h

    { pathair: pathair, khakar: khakar, nakasi: nakasi, cycles: production_report_cycles(from, to) }
  end

  # Per-day sums of `columns` over one stage's books, plus the period totals
  # and (optionally) one column split by another per day.
  def production_stage_days(books, date_col, columns, split_by: nil, split_col: nil)
    rows = books.unscope(:order).pluck(:id, date_col)
    ids  = rows.map(&:first)
    sums = daily_book_sums(ids, columns)
    split = split_by ? daily_book_split(ids, split_by, split_col) : {}

    days = Hash.new { |h, k| h[k] = { date: k, books: 0, split: Hash.new(0.0) }.merge(columns.to_h { |c| [c, 0.0] }) }
    rows.each do |id, t|
      d = days[t&.to_date]
      d[:books] += 1
      columns.each { |c| d[c] += sums.dig(id, c).to_f }
      split[id]&.each { |key, q| d[:split][key] += q }
    end
    list = days.values.sort_by { |d| d[:date] || Date.new(1970) }

    totals = columns.to_h { |c| [c, list.sum { |d| d[c] }] }
    totals[:books] = list.sum { |d| d[:books] }
    split_totals = list.each_with_object(Hash.new(0.0)) { |d, acc| d[:split].each { |k, q| acc[k] += q } }
    { days: list, totals: totals, split_totals: split_totals, split_keys: split_totals.select { |_, q| q.positive? }.keys.sort }
  end

  # Loading and firing cycles started in the window — every status, with the
  # status shown. The old report split them into three tables by status,
  # which is where a cycle is NOW, so a finished firing vanished from the
  # "Jalai" table the moment it moved on to unloading. nil when the tenant
  # has never recorded a cycle (no entry screen exists any more).
  def production_report_cycles(from, to)
    return nil unless ProductionCycle.exists?

    cycles = ProductionCycle.where(start_date: from.to_date..to.to_date).order(:start_date, :id).to_a
    blocks = ProductionBlock.where(production_cycle_id: cycles.map(&:id)).group(:production_cycle_id)
                            .pluck(:production_cycle_id, Arel.sql('COALESCE(SUM(bricks_quantity),0)'), Arel.sql('COALESCE(SUM(tiles_quantity),0)'))
                            .to_h { |id, b, t| [id, [b.to_i, t.to_i]] }
    cycles.map do |c|
      loaded_b, loaded_t = blocks[c.id] || [0, 0]
      fired = c.total_bricks.to_f
      { cycle: c, loaded_bricks: loaded_b, loaded_tiles: loaded_t, lines: c.lines.to_i, fired: fired,
        fuel: c.total_item_quantity.to_f, cost: c.total_cost.to_f,
        per_thousand: fired.positive? ? c.total_cost.to_f / fired * 1000 : nil,
        per_ton: c.per_ton_bricks.to_f.positive? ? c.per_ton_bricks.to_f : nil }
    end
  end

  # Raw-product titles by id, for bricks / tiles labels.
  def daily_book_raw_titles
    @daily_book_raw_titles ||= RawProduct.order(:id).pluck(:id, :title).to_h
  end

  # A date-param value as YYYY-MM-DD for the range picker, whatever shape the
  # controller left it in (Date, Time, or a "YYYY-MM-DD HH:MM:SS" string).
  def daily_book_date_value(value)
    return '' if value.blank?

    (value.respond_to?(:strftime) ? value : Time.zone.parse(value.to_s)).strftime('%Y-%m-%d')
  rescue StandardError
    ''
  end
end
