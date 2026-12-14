# frozen_string_literal: true

# Wording and links for ProductStockLog rows (the Stock history card on the
# product, item and Stock Detail pages, and the Stock Logs page).
module StockLogsHelper
  # The request action that made a change, as the verb shown beside its cause.
  STOCK_LOG_ACTIONS = {
    'create' => 'created', 'update' => 'edited', 'destroy' => 'deleted',
    'restore' => 'restored', 'really_destroy' => 'deleted permanently'
  }.freeze

  # What each kind of document is called, as a cause and in the Stock Logs
  # page's Cause filter (ProductStockLogsController takes its keys).
  STOCK_LOG_SOURCES = {
    'Sale' => 'Sales invoice', 'Purchase' => 'Purchase',
    'SaleReturn' => 'Sale return', 'PurchaseReturn' => 'Purchase return',
    'Settlement' => 'Damage / settlement', 'PurchaseSaleDetail' => 'Invoice (legacy)',
    'DailyBook' => 'Daily book', 'ProductStock' => 'Stock detail',
    'DailyProduction' => 'Daily production'
  }.freeze

  # The screen, for a change no document was recorded for (keyed by the last
  # segment of the controller path).
  STOCK_LOG_SCREENS = {
    'products' => 'Product form', 'items' => 'Item form',
    'product_stock_exchanges' => 'Stock exchange', 'salary_details' => 'Production',
    'bulk_imports' => 'Bulk import', 'daily_books' => 'Daily book',
    'purchase_sale_details' => 'Invoice (legacy)', 'daily_productions' => 'Daily production'
  }.freeze

  # [label, path] for what caused the change: the document when one was
  # recorded (path nil when it has no page or no longer exists), else the
  # screen that made it.
  def stock_log_cause(log)
    stock_log_document(log) || [stock_log_screen(log), stock_log_screen_path(log)]
  end

  # "edited", "deleted", ... — nil when the change came from no request.
  def stock_log_action(log)
    action = log.origin.to_s.split('#', 2).last
    return if action.blank?

    STOCK_LOG_ACTIONS.fetch(action, action.humanize.downcase)
  end

  # The signed change as a pill: green for stock in, red for stock out.
  def stock_log_change(log)
    quantity = log.quantity.to_f
    figure = number_with_precision(quantity.abs, precision: 2, strip_insignificant_zeros: true, delimiter: ',')
    content_tag(:span, "#{quantity.positive? ? '+' : '−'}#{figure}",
                class: "crm-pill #{quantity.positive? ? 'crm-pill--success' : 'crm-pill--danger'} crm-t-num",
                title: quantity.positive? ? 'Stock in' : 'Stock out')
  end

  def stock_log_figure(value)
    number_with_precision(value.to_f, precision: 2, strip_insignificant_zeros: true, delimiter: ',')
  end

  # The product or raw item a row is for: its name, linked to its page while it
  # still has one, over what the figures are — its stock, or for a Stock Detail
  # change that row's.
  def stock_log_stockable_cell(log)
    stockable = log.stockable
    live = stockable.present? && !stockable.paranoia_destroyed?
    name = stockable&.title.presence || "##{log.stockable_id}"
    path = live && stock_log_record_path(stockable)
    kind = if log.source_type == 'ProductStock' then 'Stock detail'
           elsif log.stockable_type == 'Item' then 'Raw item'
           else 'Product'
           end
    safe_join([path ? link_to(name, path, class: 'crm-link') : name,
               content_tag(:div, live ? kind : "#{kind} · deleted", class: 'crm-cell-sub')])
  end

  # The Stock Logs page's filter for a record's changes (for a Stock Detail
  # row, its product's, which take in the row's).
  def stock_log_filter_params(record)
    case record
    when Item         then { item_id: record.id }
    when ProductStock then { product_id: record.product_id }
    else { product_id: record.id }
    end
  end

  private

  def stock_log_document(log)
    return if log.source_type.blank?

    sys   = @pos_setting_sys_type_downcase
    id    = log.source_id
    label = "#{STOCK_LOG_SOURCES.fetch(log.source_type) { log.source_type.underscore.humanize }} ##{id}"
    # Archived or deleted since: its page would 404, so name it without a link.
    # (Callers preload :source, so this costs no query per row.)
    return ["#{label} (deleted)", nil] unless log.source

    # A voucher with a code is named by it, "Sale SI-0001".
    label = label.sub("##{id}", log.source.code_or_number) if log.source.respond_to?(:code_or_number)

    # A daily production's voucher: named after, and linked to, the run that
    # makes and changes it.
    if log.source_type == 'Settlement' && log.source.kind_Production? && (run = log.source.daily_production)
      return ["Daily production ##{run.id}", daily_production_path(run)]
    end

    path =
      case log.source_type
      when 'Sale'           then stock_log_path { v2_route("v2_#{sys}_sales_invoice_path", id) }
      when 'Purchase'       then stock_log_path { v2_route("v2_#{sys}_purchase_path", id) }
      when 'SaleReturn'     then stock_log_path { v2_route("v2_#{sys}_sale_return_path", id) }
      when 'PurchaseReturn' then stock_log_path { v2_route("v2_#{sys}_purchase_return_path", id) }
      # Which list it is on depends on its direction.
      when 'Settlement'
        stock_log_path { v2_route("v2_#{sys}_#{log.source.purchase? ? 'purchase' : 'sale'}_settlement_path", id) }
      when 'PurchaseSaleDetail' then stock_log_legacy_invoice_path(id)
      when 'ProductStock'       then stock_log_path { v2_route("v2_#{sys}_product_stock_path", id) }
      when 'DailyProduction'    then daily_production_path(id)
      end
    [label, path]
  end

  # A product's or item's own page.
  def stock_log_record_path(record)
    kind = record.is_a?(Item) ? 'item' : 'product'
    stock_log_path { v2_route("v2_#{@pos_setting_sys_type_downcase}_#{kind}_path", record.id) }
  end

  def stock_log_screen(log)
    screen = log.origin.to_s.split('#', 2).first.to_s.split('/').last
    return 'System' if screen.blank?

    label = STOCK_LOG_SCREENS.fetch(screen, screen.humanize)
    screen == 'purchase_sale_details' && log.origin_id.present? ? "#{label} ##{log.origin_id}" : label
  end

  # The legacy invoice screens edit stock directly rather than through their
  # lines, so those rows carry the invoice only as the request's record id.
  def stock_log_screen_path(log)
    return unless log.origin.to_s.include?('purchase_sale_details#') && log.origin_id.present?

    stock_log_legacy_invoice_path(log.origin_id)
  end

  # A legacy invoice opens as the split invoice it was copied into
  # (VoucherSplit::Backfill); one never copied has no page to open.
  def stock_log_legacy_invoice_path(id)
    copy = VoucherQuery.copy_of(id)
    copy && stock_log_path { voucher_record_path(copy) }
  end

  # A route that does not exist for this tenant, or a record id it cannot
  # build, means no link rather than an error on a history page.
  def stock_log_path
    yield
  rescue NoMethodError, ActionController::UrlGenerationError
    nil
  end
end
