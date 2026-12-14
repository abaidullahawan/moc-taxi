module SalaryDetailsHelper
  # --- wage books (batha) ----------------------------------------------------
  #
  # The four crew wage books — Pathair, Khakar, Nakasi and the fourth
  # department (Munshi / "vehicle") — plus the all-staff book. Each crew book
  # is a list of workers with their salary lines for a date window.
  #
  # Departments are identified by POSITION (1st Pathair, 2nd Khakar, 3rd
  # Nakasi, 4th the rest), the rule every kiln screen uses.
  WAGE_BOOK_STAGES = {
    pathair: { dept: 0, icon: 'fa-hands',         fallback: 'Pathair' },
    khakar:  { dept: 1, icon: 'fa-truck',         fallback: 'Khakar' },
    nakasi:  { dept: 2, icon: 'fa-boxes-stacked', fallback: 'Nakasi' },
    vehicle: { dept: 3, icon: 'fa-user-tie',      fallback: 'Staff' }
  }.freeze

  def wage_book_path(stage)
    case stage
    when :pathair then pather_salary_details_path
    when :khakar  then khakar_salary_details_path
    when :nakasi  then nakasi_salary_details_path
    when :vehicle then vehicle_salary_details_path
    else salary_details_path
    end
  end

  def wage_book_title(stage, departments)
    return 'All staff' if stage == :all

    departments.to_a[WAGE_BOOK_STAGES[stage][:dept]]&.title.presence || WAGE_BOOK_STAGES[stage][:fallback]
  end

  # The salary lines each crew book lists, matching the conditions the
  # controller's Staff query already applies (a Pathair line has moulded
  # output, a Khakar line picked something up, a Nakasi line unloaded
  # something; the fourth department lists every line).
  #
  # Read here, for the workers on the current page, rather than through
  # `staff.salary_details`: that association is preloaded unfiltered whenever
  # the date comes from the search form (ransack's join does not narrow an
  # `includes`), so a worker's row showed every line they ever had.
  def wage_book_lines(stage, staff_ids, from, to)
    scope = SalaryDetail.where(staff_id: staff_ids)
                        .where(created_at: from.to_date.beginning_of_day..to.to_date.end_of_day)
    scope =
      case stage
      when :pathair then scope.where('salary_details.quantity > 0 OR salary_details.raw_quantity > 0')
      when :khakar  then scope.where('salary_details.khakar_quanity > 0')
      when :nakasi  then scope.where('salary_details.quantity > 0')
      else scope
      end
    scope.includes(:raw_product, :staff_pathera, :daily_book).order(:created_at, :id)
  end

  # A worker's running balance: ledger credit minus debit (Staff#get_balance).
  # Positive is owed to the worker; negative is an advance they still owe.
  #
  # staffs.balance is NOT added on top: it is a cached copy of this same
  # figure (StaffLedgerBooksController#create and staffs#update_balance set
  # it to credit - debit), so adding it counted every rupee twice as soon as
  # the cache was filled.
  def wage_book_balances(staff_ids)
    ids = Array(staff_ids)
    return {} if ids.empty?

    ledger = StaffLedgerBook.where(staff_id: ids).group(:staff_id)
                            .sum(Arel.sql('COALESCE(credit,0) - COALESCE(debit,0)'))
    ids.to_h { |id| [id, ledger[id].to_f] }
  end

  # Where a salary line is edited. A line written by a daily book belongs to
  # that book: editing it anywhere else skips the stock and ground figures
  # the book keeps in step (see SalaryDetailsController#edit). Standalone
  # entries — credits, returns — use their own form.
  def salary_line_edit_path(line)
    book = line.daily_book
    return edit_salary_detail_path(line) if book.nil?

    idx = wage_book_dept_ids.index(book.department_id)
    case idx
    when 0 then edit_daily_book_path(book)
    when 2 then edit_nakasi_daily_book_path(book)
    else
      first = book.salary_details.order(:id).first
      first&.pather_salary_detail_id.present? ? edit_khakar_daily_book_path(book) : stock_edit_khakar_daily_book_path(book)
    end
  end

  def salary_line_book_path(line)
    book = line.daily_book
    return nil if book.nil?

    wage_book_dept_ids.index(book.department_id) == 0 ? daily_book_path(book) : show_khakar_daily_book_path(book)
  end

  # Money / counts for the wage pages: delimited, up to 2 decimals, no
  # trailing ".0" (number_with_delimiter on a rounded Float printed
  # "4,397.0"). Blank stays a dash rather than a zero.
  def wage_amount(value)
    return '—' if value.nil? || value.to_s.strip.empty?
    return value.to_s unless value.to_s.strip.match?(/\A-?\d+(\.\d+)?\z/) || value.is_a?(Numeric)

    number_with_precision(value.to_f, precision: 2, delimiter: ',', strip_insignificant_zeros: true)
  end

  def wage_book_dept_ids
    @wage_book_dept_ids ||= Department.order(:id).limit(4).pluck(:id)
  end
end
