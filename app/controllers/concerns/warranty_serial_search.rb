# frozen_string_literal: true

# The filters the warranty lists share -- Warranties In / Warranties Out
# (WarrantySerialsController, @model WarrantyIn / WarrantyOut) and both sides
# on one page (ProductWarrantiesController#index, @model SerialNumber): the
# Serial box and its search, the dates, the warranty period, and the pickers'
# choices. Each is a query on @model, so a serial is found by an indexed lookup
# rather than a LIKE over the product_warranties text boxes.
module WarrantySerialSearch
  extend ActiveSupport::Concern

  included do
    helper_method :can_create_return?, :module_allows?
  end

  # Matches the Serial filter's search offers for one term.
  SERIAL_SEARCH_LIMIT = 50

  # Serials listed per product in a reconciliation card, the newest first; the
  # rest are a link to that product's rows on Records.
  PRODUCT_SERIAL_LIMIT = 100

  # The printouts the pages offer besides the List PDF (?report=, rendered by
  # warranty_serials/report), as the old warranty page's two buttons did:
  # general -- Purchase Detail, Sale Detail and any returns / damage, for the
  # shop; customer -- Sale Detail alone with the shop's address and phone,
  # nothing of what was paid for it, to hand the buyer.
  WARRANTY_REPORTS = %w[general customer].freeze

  # The Serial filter's search, in the GET ?term= -> { results: [{ id, text }] }
  # shape its multi-select reads (crm_scaffold.js, remote mode): @model's
  # serials containing the term, newest first, each once, as "serial ⟶
  # product". A term of several serials (a paste, or a scanner's batch) finds
  # each of them exactly, and the filter takes them all.
  def serials
    tokens = serial_tokens(params[:term].to_s)
    return render(json: { results: [] }) if tokens.empty?

    # Serials of documents from the user's history limit on (HistoryAccess).
    scope = serial_match(within_history_rows(@model.all, :voucher_date), tokens)
    rows = scope.left_joins(:product).order(voucher_date: :desc, id: :desc)
                .limit(SERIAL_SEARCH_LIMIT * 4).pluck(:title, 'products.title')
    results = rows.uniq { |title, _| title.to_s.upcase }.first(SERIAL_SEARCH_LIMIT).map do |title, product|
      { id: title, text: helpers.arrow_label(title, product) }
    end
    render json: { results: results }
  end

  private

  # Whether the user may open a return on +side+ ('purchase' / 'sale') -- the
  # Records menu's "Create return of this serial": that side's returns module
  # shown, open to them and allowed to create, as the invoice lists' "Create
  # return" asks of theirs.
  def can_create_return?(side)
    module_allows?("#{side}_returns", :create)
  end

  # Records' order when no sort link was used: newest first, except that a
  # serial search lists each serial's rows together in the order they
  # happened -- bought, then sold, then any return.
  def default_record_sorts
    @serial_tokens.any? ? ['title asc', 'voucher_date asc', 'id asc'] : ['voucher_date desc', 'id desc']
  end

  # The report a PDF request asks for (WARRANTY_REPORTS), nil for the list.
  def warranty_report
    params[:report].presence_in(WARRANTY_REPORTS)
  end

  # +records+ -- the rows the page lists under its filters, capped as the List
  # PDF is -- as the +report+ printout, named +name+_+report+.
  def render_warranty_report(report, records, name)
    @report = report
    @serials = ExportRowLimit.load(records.includes(product: :product_category), :pdf)
    render pdf: "#{name}_#{report}",
           template: 'warranty_serials/report',
           formats: [:pdf],
           layout: 'pdf.html',
           page_size: 'A4',
           margin: { top: 6, bottom: 10, left: 6, right: 6 },
           encoding: 'UTF-8',
           footer: { right: '[page] of [topage]' },
           show_as_html: params[:debug].present?
  end

  # Whether the user may +action+ (:create / :read / :update) on another
  # module's screens -- the module shown, open to them, and that right given,
  # as that module's own list asks before offering it. Each module's
  # permission is looked up once per request.
  def module_allows?(name, action)
    @module_permissions ||= {}
    permission = @module_permissions.fetch(name) { @module_permissions[name] = module_permission_for(name) }
    permission.present? && !check_is_hidden(permission) && !check_can_accessed(permission) &&
      permission.public_send("can_#{action}").present?
  end

  # The Serial, date and warranty filters, read from the params.
  def set_serial_filters
    # The Serial filter is a multi-select (serial[]), one serial per value; a
    # link may still pass one serial, or several in a line, as plain text.
    @serial_tokens = serial_tokens(Array(params[:serial]).join("\n"))
    @serial_query = @serial_tokens.join(', ')
    @from, @to = date_range
    @warranty = params[:warranty].presence_in(%w[active expired none])
  end

  # Rows whose serial matches +tokens+: one token anywhere in the serial,
  # several exactly. A phone's other numbers (IMEI 2, serial, EID, where the
  # tenant has the columns) match the same way, so any of them finds the
  # phone; the row still lists under its IMEI 1.
  def serial_match(scope, tokens)
    return scope if tokens.empty?

    t = @model.quoted_table_name
    cols = ['title'] + Imei.columns(@model)
    return Imei.any_number(scope, tokens, cols) if tokens.size > 1

    like = "%#{@model.sanitize_sql_like(tokens.first)}%"
    scope.where("(#{cols.map { |c| "#{t}.#{c} LIKE :q" }.join(' OR ')})", q: like)
  end

  # Rows of documents from the user's history limit on (HistoryAccess). A
  # serial's status is still worked out from every row (status_sql reads the
  # whole table), so an older purchase still makes it "in stock".
  def filtered_scope
    scope = serial_match(within_history_rows(@model.all, :voucher_date), @serial_tokens)
    scope = scope.where(voucher_date: @from.beginning_of_day..) if @from
    scope = scope.where(voucher_date: ..@to.end_of_day) if @to
    case @warranty
    when 'active' then scope = scope.under_warranty
    when 'expired' then scope = scope.warranty_expired
    when 'none' then scope = scope.without_warranty_period
    end
    scope
  end

  # Several serials (pasted or scanned, split on spaces, commas or lines) are
  # matched exactly; one is matched anywhere in the serial. Lines and commas
  # always part serials; spaces do not inside a serial that has spaces of its
  # own -- "VIP S/N: 202602270561" is one serial, as the voucher's box (one
  # serial per line) saved it, not three.
  def serial_tokens(text)
    chunks = text.split(/[\r\n,]+/).map(&:strip).reject(&:blank?)
    whole = spaced_serials(chunks.select { |chunk| chunk.match?(/\s/) }, alone: chunks.size == 1)
    chunks.flat_map { |chunk| whole.include?(chunk.upcase) ? [chunk] : chunk.split(/\s+/) }
          .reject(&:blank?).uniq(&:upcase).first(500)
  end

  # Of +chunks+ (each with a space in it), the upcased ones that are a serial
  # on either side: named exactly, or -- +alone+, the search's only term --
  # found anywhere in a serial, as filtered_scope then searches it.
  def spaced_serials(chunks, alone:)
    return Set.new if chunks.empty?

    if alone
      chunk = chunks.first
      found = SerialNumber.where('serial_numbers.title LIKE ?', "%#{SerialNumber.sanitize_sql_like(chunk)}%").exists?
      found ? Set[chunk.upcase] : Set.new
    else
      SerialNumber.where(title: chunks.first(500)).distinct.pluck(:title).to_set { |title| title.upcase }
    end
  end

  # Dates the form posted (blank = no bound). With none, every date: the
  # lists used to open on the last year, but then In and Out held different
  # serials -- Out counted sales of serials bought before the year -- and did
  # not add up to Remaining.
  def date_range
    [parse_date(params[:from]), parse_date(params[:to])]
  end

  def parse_date(value)
    Date.iso8601(value.to_s) if value.present?
  rescue ArgumentError
    nil
  end

  def voucher_associations
    %i[purchase sale sale_return purchase_return settlement serial_adjustment].select do |assoc|
      @model.reflect_on_association(assoc) &&
        @model.connection.schema_cache.columns_hash(@model.table_name).key?("#{assoc}_id")
    end
  end

  # The Voucher no. filter: a voucher of any kind with that id, on whichever
  # voucher keys @model has (the Type filter narrows it to one kind).
  def voucher_keys_sql
    t = @model.quoted_table_name
    keys = VoucherLinked::VOUCHER_KEYS.keys & @model.voucher_keys
    "(#{keys.map { |key| "#{t}.#{key} = :n" }.join(' OR ')})"
  end

  def voucher_number
    params[:voucher].to_s.strip[/\A\d+\z/]
  end

  # The reconciliation cards (SerialNumber::CARDS) over the listed rows:
  # card key => its count and its products, each with its own serials
  # (reconciliation_cell), then 'remaining' -- the purchased serials still in
  # stock -- and 'other', rows of a kind no card names (a legacy row with no
  # kind), shown only when there are any.
  #
  # movement_sql: each row's way as SQL ('in' / 'out'; a page table's is its
  # own). stock_sql: the standing of a bought row ('in_stock' while in
  # stock), or NULL where the page has no Remaining.
  def warranty_cards(listed, movement_sql:, stock_sql: 'NULL')
    t = @model.quoted_table_name
    sub = listed.reorder(nil).except(:select, :includes, :preload, :eager_load, :limit, :offset)
                .select(Arel.sql("#{t}.id, #{t}.title, #{t}.product_id, #{t}.serial_type, #{t}.voucher_date, " \
                                 "#{movement_sql} AS movement, #{stock_sql} AS stock_status"))
    rows = @model.connection.select_rows(
      "SELECT x.title, x.product_id, x.movement, x.serial_type, x.stock_status FROM (#{sub.to_sql}) x " \
      'ORDER BY x.voucher_date DESC, x.id DESC'
    )
    products = Product.unscoped.where(id: rows.map(&:second).uniq).pluck(:id, :title, :code, :stock, :with_serial)
                      .to_h { |id, title, code, stock, tracked| [id, { title: title, code: code, stock: stock, tracked: tracked }] }
    by_card = rows.group_by { |_, _, movement, kind, _| SerialNumber.card_for(movement, kind)&.fetch(:key) || 'other' }

    keys = SerialNumber::CARDS.values.flatten.map { |card| card[:key] } + ['other']
    keys.index_with { |key| reconciliation_cell(by_card.fetch(key, []), products) }
        .merge('remaining' => remaining_cell(rows.select { |row| row.last == 'in_stock' }, products))
  end

  # Remaining, with each product tracked by serial given its serials in stock
  # on every date (in_stock), whatever the filters list, so the card can mark
  # the ones that do not match their stock.
  def remaining_cell(rows, products)
    cell = reconciliation_cell(rows, products)
    tracked = cell[:products].select { |product| product[:tracked] }
    counts = SerialNumber.in_stock_counts(tracked.map { |product| product[:id] })
    tracked.each { |product| product[:in_stock] = counts.fetch(product[:id], 0) }
    cell
  end

  # Every serial +listed+ holds, newest first, one a line: a reconciliation
  # row's copy button asks for its Records filter as text (.txt), since the
  # row itself lists only the newest PRODUCT_SERIAL_LIMIT.
  def serial_lines(listed)
    listed.reorder(voucher_date: :desc, id: :desc).pluck(:title).join("\n")
  end

  # One reconciliation card from rows [serial, product_id, ...], the newest
  # first: its count, and per product -- by title -- the product (products:
  # id => { title:, code:, stock: }), how many of its serials the card holds
  # and the newest PRODUCT_SERIAL_LIMIT of them.
  def reconciliation_cell(rows, products)
    per_product = rows.group_by(&:second).map do |id, list|
      products.fetch(id, {}).merge(id: id, count: list.size, serials: list.first(PRODUCT_SERIAL_LIMIT).map(&:first))
    end
    { count: rows.size, products: per_product.sort_by { |p| [p[:title].to_s.downcase, p[:id].to_i] } }
  end

  # Only what @model holds, so the pickers stay short: the products and
  # parties with serials on it, and the voucher kinds it has.
  def set_filter_choices
    on_list = @model.all
    @products = Product.where(id: on_list.distinct.select(:product_id)).order(:title)
    @parties = SysUser.where(id: on_list.distinct.select(:sys_user_id)).order(:name)
    @item_types = ItemType.all
    @kinds = on_list.distinct.pluck(:serial_type).compact.sort
  end
end
