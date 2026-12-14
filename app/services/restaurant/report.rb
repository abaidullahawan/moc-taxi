# frozen_string_literal: true

module Restaurant
  # The restaurant's figures for a period of business days (an order counts on
  # its business_date: the day the restaurant opened for it -- Restaurant
  # check-in -- so a night past midnight is one day), against the same number
  # of days just before. A period can also be one opening of the restaurant
  # exactly (?opening=), against the opening before it. Sales are the bills (Restaurant::BillOrder): each billed
  # order's Sale, net of its discount -- what the customer owes, service charge
  # included (VoucherHeader#ledger_bill). A sale deleted since is not counted.
  #
  #   report = Restaurant::Report.new(Restaurant::Report::Period.from_params(params))
  #   report.totals  # { orders:, net:, discount:, service:, dishes: }
  class Report
    NET = 'COALESCE(sales.total_bill, 0) - COALESCE(sales.discount_price, 0) - COALESCE(sales.vat, 0)'
    LINE_VALUE = 'restaurant_order_items.quantity * restaurant_order_items.unit_price'

    # A run of business days: a preset (today, last 7 days ...), a custom
    # from / to (at most MAX_DAYS long), or one opening of the restaurant.
    # #previous is the same length just before, or the opening before.
    class Period
      MAX_DAYS = 366
      PRESETS = {
        'today' => 'Today', 'yesterday' => 'Yesterday', 'last_7' => 'Last 7 days',
        'last_30' => 'Last 30 days', 'this_month' => 'This month', 'last_month' => 'Last month'
      }.freeze

      attr_reader :key, :from, :to, :opening

      def self.from_params(params, today: Date.current)
        if params[:opening].present? && (opening = Opening.find_by(id: params[:opening]))
          return for_opening(opening)
        end
        if params[:from].present? || params[:to].present?
          from = parse(params[:from]) || parse(params[:to]) || today
          to = parse(params[:to]) || from
          from, to = [from, to].minmax
          return new('custom', [from, to - (MAX_DAYS - 1)].max, to)
        end

        case params[:range]
        when 'yesterday' then new('yesterday', today - 1, today - 1)
        when 'last_7' then new('last_7', today - 6, today)
        when 'last_30' then new('last_30', today - 29, today)
        when 'this_month' then new('this_month', today.beginning_of_month, today)
        when 'last_month' then new('last_month', (today - today.day).beginning_of_month, today - today.day)
        else new('today', today, today)
        end
      end

      def self.parse(value)
        Date.iso8601(value.to_s)
      rescue Date::Error
        nil
      end

      def self.for_opening(opening)
        new('opening', opening.business_date, opening.business_date, opening: opening)
      end

      def initialize(key, from, to, opening: nil)
        @key = key
        @from = from
        @to = to
        @opening = opening
      end

      # The orders of the period: its opening's, or those of its business days.
      # (The opening before the first is an empty one: no orders.)
      def orders(scope = Order.all)
        return scope.where(business_date: range) unless opening

        opening.persisted? ? scope.where(opening_id: opening.id) : scope.none
      end

      # The clock time it covers: the opening's hours, or its whole days.
      def time_range
        return opening.opened_at..(opening.closed_at || Time.current) if opening

        from.beginning_of_day..to.end_of_day
      end

      def range
        from..to
      end

      def days
        (to - from).to_i + 1
      end

      def single_day?
        from == to
      end

      def previous
        if opening
          before = Opening.where('opened_at < ?', opening.opened_at).latest_first.first
          return before ? self.class.for_opening(before) : self.class.new('previous', from - 1, from - 1, opening: Opening.new)
        end

        self.class.new('previous', from - days, from - 1)
      end

      def label
        return "opening of #{opening.label}" if opening&.persisted?
        return from.strftime('%-d %b %Y') if single_day?
        return "#{from.strftime('%-d')} – #{to.strftime('%-d %b %Y')}" if from.month == to.month && from.year == to.year

        "#{from.strftime('%-d %b')} – #{to.strftime('%-d %b %Y')}"
      end
    end

    attr_reader :period

    def initialize(period)
      @period = period
    end

    def totals
      @totals ||= totals_for(period)
    end

    def previous_totals
      @previous_totals ||= totals_for(period.previous)
    end

    # { hour (0-23) => [orders, net] }, by the hour each order was opened.
    def by_hour
      hours = (0..23).to_h { |hour| [hour, [0, 0.to_d]] }
      billed.joins(:sale).pluck(:opened_at, Arel.sql(NET)).each do |opened_at, net|
        slot = hours[opened_at.in_time_zone.hour]
        slot[0] += 1
        slot[1] += net.to_d
      end
      hours
    end

    # [{ type:, orders:, net: }], biggest first.
    def by_type
      billed.joins(:sale).group(:order_type).pluck(:order_type, Arel.sql('COUNT(*)'), Arel.sql("SUM(#{NET})"))
            .map { |type, count, net| { type: type, orders: count, net: net.to_d } }
            .sort_by { |row| -row[:net] }
    end

    # Dine-in: bills, and the average and longest time from opening to bill.
    def table_time
      spans = billed.dine_in.where.not(closed_at: nil).pluck(:opened_at, :closed_at).map { |open, close| close - open }
      { bills: spans.size, average: spans.empty? ? nil : spans.sum / spans.size, longest: spans.max }
    end

    # Cancelled orders, and dishes removed from orders that went on (voids).
    def losses
      cancelled = period.orders(Order.cancelled)
      removed = removed_items
      {
        cancelled_orders: cancelled.count,
        cancelled_value: OrderItem.joins(:order).merge(cancelled).sum(Arel.sql(LINE_VALUE)).to_d,
        removed_dishes: removed.sum(:quantity).to_d,
        removed_value: removed.sum(Arel.sql(LINE_VALUE)).to_d,
        reasons: removed.group(:void_reason).order(Arel.sql('COUNT(*) DESC')).limit(5).count
      }
    end

    # [{ name:, hours: (seconds), shifts: }] from Staff check-in: shifts that
    # began in the period and were checked out.
    def staff_hours
      rows = DailyAttendance.where(check_in: period.time_range).where.not(check_out: nil)
                            .pluck(:staff_id, :check_in, :check_out)
      names = Staff.with_deleted.where(id: rows.map(&:first).uniq).to_h { |staff| [staff.id, staff.name] }
      rows.group_by(&:first).map do |id, shifts|
        { name: names[id] || 'Deleted staff', hours: shifts.sum { |_, check_in, check_out| check_out - check_in }, shifts: shifts.size }
      end.sort_by { |row| -row[:hours] }
    end

    # ---- The full reports (ReportsController's tabs) --------------------------

    LIST_LIMIT = 300
    BILL_FILTERS = %w[dine_in takeaway delivery discounted unpaid].freeze

    # Sales: a row per business day of the period, empty days included.
    def sales_days
      rows = billed.joins(:sale).group(:business_date).pluck(
        :business_date, Arel.sql('COUNT(*)'), Arel.sql('SUM(COALESCE(sales.total_bill, 0))'),
        Arel.sql('SUM(COALESCE(sales.discount_price, 0))'), Arel.sql('SUM(COALESCE(sales.service_charge, 0))'),
        Arel.sql("SUM(#{NET})"), Arel.sql('SUM(COALESCE(sales.amount, 0))')
      ).index_by(&:first)
      period.range.map do |date|
        _, orders, gross, discount, service, net, paid = rows[date]
        { date: date, orders: orders.to_i, gross: gross.to_d, discount: discount.to_d, service: service.to_d,
          net: net.to_d, paid: paid.to_d }
      end
    end

    # Bills: the period's billed orders, newest first, narrowed by filter
    # (an order type, "discounted" or "unpaid"). A relation, for paging.
    def bills(filter = nil)
      scope = billed.joins(:sale).includes(:table, :waiter, :customer, :items, sale: :account)
                    .order(business_date: :desc, opened_at: :desc)
      case filter.to_s
      when *Order.order_types.keys then scope.where(order_type: filter)
      when 'discounted' then scope.where('sales.discount_price > 0')
      when 'unpaid' then scope.where("#{NET} - COALESCE(sales.amount, 0) > 0.005")
      else scope
      end
    end

    # { bills:, net:, paid:, discount: } over every bill a filter keeps.
    def bill_totals(filter = nil)
      count, net, paid, discount = bills(filter).unscope(:includes, :order).pick(
        Arel.sql('COUNT(*)'), Arel.sql("SUM(#{NET})"), Arel.sql('SUM(COALESCE(sales.amount, 0))'),
        Arel.sql('SUM(COALESCE(sales.discount_price, 0))')
      )
      { bills: count.to_i, net: net.to_d, paid: paid.to_d, discount: discount.to_d }
    end

    # Dishes: every dish sold, most money first, with its category and in
    # how many bills it was.
    def dishes
      rows = OrderItem.live.joins(:order).merge(billed).group(:product_id)
                      .order(Arel.sql("SUM(#{LINE_VALUE}) DESC"))
                      .pluck(:product_id, Arel.sql('SUM(restaurant_order_items.quantity)'), Arel.sql("SUM(#{LINE_VALUE})"),
                             Arel.sql('COUNT(DISTINCT restaurant_order_items.order_id)'))
      products = Product.with_deleted.where(id: rows.map(&:first)).includes(:product_category).index_by(&:id)
      rows.map do |id, quantity, value, bills|
        product = products[id]
        { title: product&.title || 'Deleted dish', category: product&.product_category&.title || 'No category',
          quantity: quantity.to_d, value: value.to_d, bills: bills.to_i,
          average: quantity.to_d.positive? ? value.to_d / quantity.to_d : 0.to_d }
      end
    end

    # Waiters: bills, sales, average bill, dishes sold and dishes removed.
    def waiters
      dishes = OrderItem.live.joins(:order).merge(billed).group('restaurant_orders.staff_id').sum(:quantity)
      removed = removed_items.group('restaurant_orders.staff_id').sum(:quantity)
      ids = (by_waiter_rows.map(&:first) + removed.keys).uniq
      names = Staff.with_deleted.where(id: ids.compact).to_h { |staff| [staff.id, staff.name] }
      sold = by_waiter_rows.to_h { |id, count, net| [id, [count.to_i, net.to_d]] }
      ids.map do |id|
        orders, net = sold.fetch(id, [0, 0.to_d])
        { name: id ? names[id] || 'Deleted staff' : 'No waiter', orders: orders, net: net,
          average: orders.positive? ? net / orders : 0.to_d, dishes: dishes[id].to_d, removed: removed[id].to_d }
      end.sort_by { |row| -row[:net] }
    end

    # Payments: per account, how many bills were paid into it and how much.
    def accounts
      rows = billed.joins(:sale).where('COALESCE(sales.amount, 0) > 0').group('sales.account_id')
                   .pluck('sales.account_id', Arel.sql('COUNT(*)'), Arel.sql('SUM(sales.amount)'))
      titles = Account.unscoped.where(id: rows.map(&:first).compact).pluck(:id, :title).to_h
      rows.map { |id, count, paid| { name: titles[id] || 'No account', bills: count.to_i, paid: paid.to_d } }
          .sort_by { |row| -row[:paid] }
    end

    # Tables: every table in use, by area, with its bills, sales, average
    # bill and average time from opening to bill -- tables with no bills too.
    def tables
      dine_in = billed.dine_in.joins(:sale)
      sold = dine_in.group(:table_id).pluck(:table_id, Arel.sql('COUNT(*)'), Arel.sql("SUM(#{NET})")).index_by(&:first)
      spans = dine_in.where.not(closed_at: nil).pluck(:table_id, :opened_at, :closed_at)
                     .group_by(&:first).transform_values { |list| list.map { |_, open, close| close - open } }
      Table.where(id: sold.keys).or(Table.active).includes(:dining_area).to_a
           .sort_by { |table| [table.dining_area&.sort_order.to_i, table.dining_area&.name.to_s, table.sort_order, table.name] }
           .map do |table|
             _, count, net = sold[table.id]
             times = spans.fetch(table.id, [])
             { name: table.name, area: table.dining_area&.name, bills: count.to_i, net: net.to_d,
               average: count.to_i.positive? ? net.to_d / count.to_i : 0.to_d,
               time: times.empty? ? nil : times.sum / times.size }
           end
    end

    # Cancelled orders, latest first (up to LIST_LIMIT), with their value,
    # reason and who cancelled them.
    def cancelled_orders
      orders = period.orders(Order.cancelled).includes(:table, :items)
                    .order(closed_at: :desc).limit(LIST_LIMIT).to_a
      users = user_names(orders.map(&:closed_by_id))
      orders.map do |order|
        { order: order, value: order.items.sum(&:line_total), reason: order.cancel_reason, by: users[order.closed_by_id] }
      end
    end

    # Dishes removed after going to the kitchen, on orders that went on.
    def removed_dishes
      items = removed_items.includes(:product, order: :table).order(voided_at: :desc).limit(LIST_LIMIT).to_a
      users = user_names(items.map(&:voided_by_id))
      items.map { |item| { item: item, value: item.line_total, by: users[item.voided_by_id] } }
    end

    # When the restaurant was open in the period (Restaurant check-in).
    def openings
      return [period.opening].select(&:persisted?) if period.opening

      Opening.where(business_date: period.range).order(:opened_at).to_a
    end

    # Every shift that began in the period, latest first, open ones included.
    def shifts
      DailyAttendance.where(check_in: period.time_range).includes(:staff).order(check_in: :desc).limit(LIST_LIMIT).to_a
    end

    private

    def billed(slice = period)
      slice.orders(Order.billed)
    end

    # Dishes taken off orders that went on (voids), in the period.
    def removed_items
      OrderItem.void.joins(:order).merge(period.orders(Order.where.not(status: Order.statuses[:cancelled])))
    end

    def by_waiter_rows
      @by_waiter_rows ||= billed.joins(:sale).group(:staff_id)
                                .pluck(:staff_id, Arel.sql('COUNT(*)'), Arel.sql("SUM(#{NET})"))
    end

    # users is one table across companies; only names are read, by id.
    def user_names(ids)
      ids = ids.compact.uniq
      ids.empty? ? {} : User.where(id: ids).pluck(:id, :name).to_h
    end

    def totals_for(slice)
      orders, net, discount, service = billed(slice).joins(:sale).pick(
        Arel.sql('COUNT(*)'), Arel.sql("SUM(#{NET})"), Arel.sql('SUM(COALESCE(sales.discount_price, 0))'),
        Arel.sql('SUM(COALESCE(sales.service_charge, 0))')
      )
      dishes = OrderItem.live.joins(:order).merge(billed(slice)).sum(:quantity)
      net = net.to_d
      { orders: orders.to_i, net: net, discount: discount.to_d, service: service.to_d, dishes: dishes.to_d,
        average: orders.to_i.positive? ? net / orders.to_i : 0.to_d }
    end
  end
end
