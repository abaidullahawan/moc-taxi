# frozen_string_literal: true

# Side-effects for creating / updating split vouchers (Purchase + Sale).
#
# The v2 PurchasesController (and the SalesInvoicesController that inherits
# from it) used to do a bare `save!` / `update!`.  The legacy
# app/controllers/pos/purchase_sale_details_controller.rb did a great deal
# more on the Sale side: it wrote the customer LedgerBook (with a running
# balance), stamped voucher_id / user_name, created carriage & loading
# salary details, re-averaged product cost on quantity edits, reconciled the
# MobileShop warranty list, sent SMS and enqueued the balance-recompute jobs.
#
# This concern reproduces that behaviour for both sides so the new tables
# behave the same as the legacy shared table.  Everything keys off
# #voucher_sale_side? (true for Sale) so the Purchase side keeps its lighter
# behaviour, exactly like the legacy `transaction_type == 'Sale'` branches.
module VoucherPersistence
  extend ActiveSupport::Concern
  include PrefillsTransactionDate
  include QueuesBalanceJobs
  include BrowserMatchedInvoicePdf

  included do
    before_action :set_voucher_form_users, only: %i[new edit create update]
    helper_method :bcfm_receipt?, :asons_invoice?, :asons_sale_invoice?
  end

  private

  # ---- form ------------------------------------------------------------

  # What the legacy voucher preset on a new one: the user's own account, the
  # walk-in customer on a sale (PosSetting extra_settings customer_sale_id),
  # and the date from ?transaction_date=.
  def prepare_new_voucher(record)
    record.account_id ||= current_user&.user_account
    record.branch_id ||= Current.default_branch_id if record.has_attribute?(:branch_id)
    if @model_name == 'Sale'
      record.sys_user_id ||= @pos_setting&.extra_settings.try(:[], 'customer_sale_id').presence
      echo_line_stock(record)
    end
    apply_transaction_date_to(record)
  end

  # A voucher made from another document -- an invoice being returned or
  # settled, an order being delivered -- opens in that document's branch. One
  # of a branch the user may not use is not found.
  def inherit_branch(record, source)
    # One older than the user may see is refused too (HistoryAccess).
    check_history!(source)
    allowed = Current.allowed_branch_ids
    return unless allowed && record.has_attribute?(:branch_id) && source.respond_to?(:branch_id)
    raise ActiveRecord::RecordNotFound unless source.in_allowed_branch?

    record.branch_id = Branch.public_id(source.branch_id)
  end

  # The lines a new sale opens with (a duplicate, an order's lines, ?source_id=)
  # were never picked, and picking is what echoes the product's stock into the
  # row (set_sale writes it to comment -> .stock / .product-stock). Without it
  # the Stock column read "—" and costUpdateReturn had no stock to cap the
  # quantity at, so a duplicate could sell more than was in stock. Echo the
  # stock here as set_sale would. Not on a return line: it gives stock back.
  def echo_line_stock(record)
    lines = record.line_items.select { |li| li.product_id? && !li.Return_type? && li.comment.blank? }
    stock = BranchStock.quantities(Product, lines.map(&:product_id), voucher_stock_branch_ids(record))
    lines.each { |li| li.comment = stock[li.product_id] if stock.key?(li.product_id) }
  end

  # The branches a voucher's stock figures are read for: its own (nil = the
  # total, with one branch).
  def voucher_stock_branch_ids(record)
    return nil unless Current.allowed_branch_ids && record.has_attribute?(:branch_id)

    [Branch.public_id(record.branch_id)]
  end

  # Where Create returns to: the page #new was opened from. Not a printed
  # invoice, though — after Save with Print the print page forwards to #new, so
  # it is the referrer, and remembering it sent the next plain Create back to
  # reprint the previous voucher. Update never reads this (it goes to the list).
  def remember_voucher_return_url
    referrer = request.referrer
    session[:redirect_url] = referrer.to_s.match?(/[?&]print=/) ? nil : referrer
  end

  LINE_COPY_ATTRIBUTES = %w[
    product_id item_id quantity cost_price sale_price total_cost_price total_sale_price
    discount_price gst gst_amount purchase_sale_type extra_expence extra_quantity
    marla square_feet size_12 size_13 expiry_date
  ].freeze

  # ?duplicate=true&id=: a new voucher with the same party, figures and lines,
  # nothing paid yet (the legacy duplicate zeroed the amount the same way). A
  # bare dup copied the header only, so the copy opened with no lines.
  #
  # Serials are not copied -- one is on a single voucher -- but the form is
  # told it holds a copy (@voucher_copy), so it opens an empty serials row for
  # each product tracked by serial number, as picking the product would have.
  def duplicate_voucher(source)
    raise ActiveRecord::RecordNotFound if source.respond_to?(:in_allowed_branch?) && !source.in_allowed_branch?
    check_history!(source)

    @voucher_copy = true
    copy = source.dup
    copy.amount     = 0
    copy.voucher_id = nil
    copy.user_name  = nil
    source.line_items.each { |line| copy.line_items.build(line.attributes.slice(*LINE_COPY_ATTRIBUTES)) }
    copy
  end

  # ---- invoice ---------------------------------------------------------

  # show?pdf=true: the printed invoice (v2/zerobase/purchases/invoice, on the
  # legacy voucher's invoice partials), sized and margined from PosSetting as
  # the legacy voucher was. With ?print=true — "Save with Print" — it is the
  # printable page that opens the print dialog, as the legacy POS receipt was.
  def render_voucher_invoice
    @id = @model_object.voucher_id
    @qr_svg_base64 = invoice_qr_svg_base64
    pdf_name = "#{@model_object.sys_user&.name} #{@model_object.class.name.titleize} #{@model_object.code_or_number}".squish
    # "Save with Print" is the HTML page, printed by the browser under its
    # <title> (layouts/pdf); the PDF gets the same name from BackgroundPdf:
    # "ESCO Purchase Return #2 12-10-2026".
    @pdf_document_title = background_pdf_name(pdf_name) if params[:print].present?
    # The asons invoice draws the company name itself (layouts/pdf skips its header).
    @skip_pdf_header = asons_invoice?
    as_html = params[:debug].present? || params[:print].present?
    # Only the page wkhtmltopdf draws is zoomed and framed, so the PDF matches
    # Save with Print (BrowserMatchedInvoicePdf).
    @pdf_zoom = BrowserMatchedInvoicePdf::ZOOM unless as_html
    page_size = @pos_setting&.purchase_sale_detail_show_page_size.presence || 'A4'
    # The browser prints it: layouts/pdf leaves it no top/bottom page margin to
    # draw its date, title, URL and page number in.
    @browser_print = as_html
    request.format = 'pdf'
    respond_to do |format|
      format.pdf do
        render pdf: pdf_name,
               template: voucher_print_template,
               layout: bcfm_receipt? ? 'pdf_bcfm.html' : 'pdf.html',
               page_size: page_size,
               margin: browser_matched_pdf_margins(page_size),
               encoding: 'UTF-8',
               show_as_html: as_html
      end
    end
  end

  # The bcfm company prints its sales on its own receipt and page layout, as the
  # legacy voucher's create.pdf did (create_order_show_bcfm, pdf_bcfm.html).
  def bcfm_receipt?
    @model_name == 'Sale' && current_user&.company_type == 'bcfm'
  end

  # The asons company (AL - Inayat & Sons) prints sales and purchases on its
  # own "Bill To" invoice (v2/zerobase/purchases/partials/_asons_sale_invoice),
  # as the legacy POS dynamic_pdf did. A gate pass or GST invoice keeps the
  # shared layout, which has those columns.
  def asons_invoice?
    %w[Sale Purchase].include?(@model_name) && current_user&.company_type == 'asons' &&
      params[:gatepass].blank? && !helpers.voucher_gst_mode?
  end

  # Alias kept for older call sites / comments.
  alias asons_sale_invoice? asons_invoice?

  # The invoice layout; a document that is not an invoice (Damage / Settlement)
  # overrides it.
  def voucher_print_template
    'v2/zerobase/purchases/invoice'
  end

  def invoice_qr_svg_base64
    return unless @pos_setting&.is_qr.present? && @pos_setting&.website.present?

    require 'rqrcode'
    svg = RQRCode::QRCode.new(@pos_setting.website)
                         .as_svg(color: '000', shape_rendering: 'crispEdges', module_size: 11,
                                 standalone: true, use_path: true)
    Base64.strict_encode64(svg)
  end

  # Assignees for the Follow up rows (same list as the legacy voucher).
  def set_voucher_form_users
    roles_mask = current_user&.allowed_to_view_roles_mask_for
    @users = User.where(roles_mask: roles_mask)
                 .where('company_type = ? OR created_by_id = ?', current_user&.company_type,
                        current_user&.created_by_ids_list_to_view)
  end

  # Permitted voucher params, minus two things that must not be assigned:
  # images (attach_voucher_images adds them instead) and a cleared voucher date
  # (created_at is NOT NULL; blank means "leave it").
  def voucher_params(permitted)
    permitted = permitted.except(:purchase_sale_images)
    permitted = permitted.except(:created_at) if permitted.key?(:created_at) && permitted[:created_at].blank?
    permitted
  end

  # New uploads are added to the voucher's images. Assigning them would replace
  # the ones it already has, and Rails posts a blank entry for an empty file
  # field, so every save without a new image would have cleared them all.
  def attach_voucher_images(record)
    images = Array(params.dig(@param_key, :purchase_sale_images)).compact_blank
    record.purchase_sale_images.attach(images) if images.any?
  end

  # ---- side helpers ----------------------------------------------------

  # True for the sale-facing voucher models (Sale and its dedicated return
  # table SaleReturn).  The Purchase side (Purchase / PurchaseReturn) is false.
  def voucher_sale_side?
    %w[Sale SaleReturn].include?(@model_name)
  end

  # The order table this voucher's order_id names: a sale-side voucher delivers
  # against a sale order, a purchase-side one against a purchase order.
  def voucher_order_class
    voucher_sale_side? ? SaleOrder : PurchaseOrder
  end

  # True when the controller drives one of the dedicated return tables
  # (SaleReturn / PurchaseReturn) rather than the base Sale / Purchase table.
  def voucher_return_record?
    %w[SaleReturn PurchaseReturn].include?(@model_name)
  end

  # The header's kind for a brand-new voucher of this side.  Return tables get
  # their primary return kind by default (SaleReturn / PurchaseReturn).
  def default_voucher_kind
    if voucher_return_record?
      @model_name
    else
      voucher_sale_side? ? 'Sale' : 'Purchase'
    end
  end

  # Kinds that represent returns for this voucher side (Sale => SaleReturn,
  # OutWardReturn; Purchase => PurchaseReturn, InwardReturn).  Returns have
  # their own `return` page, so the main index/archived listings exclude them.
  def voucher_return_kinds
    @model_name.constantize.kinds.keys.select { |k| k.to_s.include?('Return') }
  end

  # ---- index -----------------------------------------------------------

  # The index footer's total quantity: every line's quantity across the whole
  # filtered result (not just this page), like the other footer totals; only
  # the searched lines' with a Product / Item search.
  def voucher_total_quantity(filtered)
    voucher_searched_lines(filtered).sum(:quantity).to_f
  end

  # The list's search on its lines (LineSearch), over params[:q]: what the
  # footer's quantity and profit and the list's reports keep a voucher's lines
  # to. Searches nothing without a Product / Item filter.
  def voucher_line_search
    @voucher_line_search ||= LineSearch.new(params[:q], line_items_assoc)
  end

  # The lines of the filtered vouchers: every one, or with a Product / Item
  # search only the lines searched for.
  def voucher_searched_lines(filtered)
    reflection = filtered.klass.reflect_on_association(line_items_assoc)
    voucher_line_search.narrow_lines(reflection.klass.where(reflection.foreign_key => filtered.reorder(nil).select(:id)))
  end

  # vouchers loaded, each with its lines loaded: every one, or only the
  # searched lines, which then are all that line_items holds (the list PDF and
  # the day CSV read the lines through it).
  def with_searched_lines(vouchers)
    records = vouchers.to_a
    return records if records.empty?

    reflection = records.first.class.reflect_on_association(line_items_assoc)
    ActiveRecord::Associations::Preloader.new(records: records, associations: line_items_assoc,
                                              scope: voucher_line_search.narrow_lines(reflection.klass.all)).call
    records
  end

  # ---- create ----------------------------------------------------------

  # Runs inside the controller's create, AFTER model_object_params have been
  # assigned but BEFORE save, to stamp voucher_id / user_name like legacy.
  #
  # The form carries user_name in a hidden field, so a new voucher posts it as
  # "" -- not nil -- and `||=` kept that blank: every voucher made on these
  # screens had no creator, and the lists' "Created by" filter (user_name_eq)
  # and the salesman dashboard found none of them. vouchers:fill_user_names
  # repairs the old ones from their PaperTrail create version.
  def stamp_new_voucher(record)
    klass = @model_name.constantize
    record.voucher_id ||= klass.where(created_at: Time.zone.now.beginning_of_day..Time.zone.now.end_of_day).count + 1
    record.user_name = current_user&.name if record.user_name.blank?
  end

  # Runs inside create AFTER a successful save!.
  def after_voucher_create(record)
    attach_voucher_images(record)
    sync_warranty_serials(record)
    link_salesman_purchase(record)

    if voucher_sale_side?
      reconcile_mobile_shop_warranties(record)
      build_customer_ledger_book(record)
      build_carriage_loading_salary_details(record)
    else
      # Purchase side: legacy reconciles the MobileShop warranty list on create
      # (app/controllers/pos/purchase_sale_details_controller.rb create, purchase
      # branch). Without this a fresh MobileShop purchase left warranty_list stale
      # until the first edit. No-op for non-MobileShop.
      reconcile_mobile_shop_warranties(record)
      build_customer_ledger_book(record)
    end

    enqueue_balance_jobs(record, bill_account: false)
    maybe_send_sms(record, :create)
  end

  # ---- update ----------------------------------------------------------

  # Snapshot taken BEFORE update!, keyed by line id, for the post-update step.
  # party / account / staff: the ones the voucher had, whose balances an edit
  # that changes them must recompute as well as the new ones'.
  def voucher_update_snapshot(record)
    {
      lines: record.line_items.to_h { |line| [line.id, line.stock_snapshot] },
      carriage_loading: record.carriage.to_f + record.loading.to_f,
      serial_products: voucher_serial_product_ids(record),
      party: { sys_user_id: record.sys_user_id, account_id: record.account_id, staff_id: record.staff_id }
    }
  end

  # Runs inside update AFTER a successful update!.
  def after_voucher_update(record, snapshot)
    attach_voucher_images(record)
    sync_warranty_serials(record)
    restock_edited_lines(record, snapshot[:lines])
    # Also the products the edit took off the voucher, whose serials it freed.
    reconcile_mobile_shop_warranties(record, also: snapshot[:serial_products].to_a)

    if voucher_sale_side?
      record.line_items.update_all('total_cost_price = cost_price * quantity')
      sync_salary_details_on_update(record, snapshot)
      record.save!
      maybe_send_sms(record, :update)
    end

    enqueue_balance_jobs(record, previous: snapshot[:party])
  end

  # ---- restore ---------------------------------------------------------

  # Brings an archived voucher back with the lines, payment and ledger entry
  # that archiving soft-deleted along with it; the lines take their stock
  # again as they come back (VoucherLineItem). The window keeps the restore to
  # those: a line removed by an earlier edit is soft-deleted too, and stays
  # removed.
  def restore_voucher(record)
    refuse_restore_of_repurchased_serials!(record)
    refuse_restore_past_return_limit!(record)
    record.restore!(recursive: true, recovery_window: RESTORE_WINDOW)
    # The restore writes the ledger entry and the bill payment back without
    # their callbacks, so the party's balance and the Sale / Purchase account's
    # are brought up to date here rather than when the job runs.
    LedgerBook.refresh_party_balances(record.sys_user_id)
    record.refresh_bill_account
    reconcile_mobile_shop_warranties(record)
    enqueue_balance_jobs(record)
  end

  # Raised by restore_voucher when the voucher cannot come back; the restore
  # actions show its message.
  class RestoreRefused < StandardError; end

  RESTORE_WINDOW = 1.minute

  # A serial is bought on one live purchase only (SerialStock#purchased). An
  # archived purchase's serials stop counting, so one can be bought again
  # meanwhile; restoring the first would then put it on two. Such a restore is
  # refused, naming the serials. Only the warranty rows the restore brings back
  # count: those archived with the purchase (a row an earlier edit removed
  # stays removed).
  def refuse_restore_of_repurchased_serials!(record)
    return unless record.is_a?(Purchase) && record.deleted_at

    window = (record.deleted_at - RESTORE_WINDOW)..(record.deleted_at + RESTORE_WINDOW)
    serials = ProductWarranty.only_deleted.where(purchase_id: record.id, deleted_at: window).pluck(:serial)
                             .flat_map { |text| WarrantySerials.serial_lines(text) }
    taken = SerialStock.taken(serials, side: 'purchase', voucher_type: 'Purchase', voucher_id: record.id)
    return if taken.empty?

    raise RestoreRefused, "Not restored: #{taken.join(', ')} #{taken.one? ? 'was' : 'were'} purchased again " \
                          'while this purchase was archived, and a serial is bought once.'
  end

  # A return takes back no more than is left to return (VoucherReturnLimit).
  # An archived return stops counting, so another return can take the same
  # goods back meanwhile; restoring the first would then return more than was
  # sold or bought. Such a restore is refused with the products' limits. Only
  # the lines the restore brings back count, as above.
  def refuse_restore_past_return_limit!(record)
    return unless record.respond_to?(:return_limit_refusals) && record.deleted_at

    window = (record.deleted_at - RESTORE_WINDOW)..(record.deleted_at + RESTORE_WINDOW)
    lines = record.line_items.only_deleted.where(deleted_at: window)
    refusals = record.return_limit_refusals(record.return_quantities(lines))
    return if refusals.empty?

    raise RestoreRefused, "Not restored: #{refusals.join('; ')}."
  end

  # ---- customer ledger -------------------------------------------------

  # The new voucher's party ledger entry: VoucherHeader#post_party_ledger!,
  # which Restaurant::BillOrder posts a restaurant bill's with as well.
  def build_customer_ledger_book(record)
    record.post_party_ledger!
  end

  # ---- carriage / loading salary details (sale side) -------------------

  def build_carriage_loading_salary_details(record)
    staff = record.staff || record.salary_details.first&.staff
    return unless staff

    staff.wage_debit = staff.wage_debit.to_f + record.carriage.to_f + record.loading.to_f
    staff.balance    = staff.balance.to_f + record.carriage.to_f + record.loading.to_f
    staff.save!

    hscheme   = @pos_setting&.sys_type == 'HousingScheme'
    date_time = hscheme ? DateTime.now : record.created_at
    date_time_loading = hscheme ? DateTime.now + 5.minutes : record.created_at
    first_product_id = record.line_items.first&.product_id

    record.salary_details.create(staff_id: record.staff_id, amount: record.carriage,
                                 comment: 'Carriage', total_balance: staff.balance - record.loading.to_f,
                                 quantity: record.purchase_sale_items_quantities, created_at: date_time,
                                 product_id: first_product_id)
    record.salary_details.create(staff_id: record.staff_id, amount: record.loading,
                                 comment: 'Loading', total_balance: staff.balance,
                                 created_at: date_time_loading, product_id: first_product_id)
  end

  def sync_salary_details_on_update(record, snapshot)
    before_cl = snapshot[:carriage_loading]

    if record.salary_details.present? && record.salary_details.first&.staff.present?
      staff = record.salary_details.first.staff
      first_product_id = record.line_items.first&.product_id

      staff.wage_debit = (record.carriage.to_f + record.loading.to_f) - before_cl + staff.wage_debit.to_f
      staff.balance    = (record.carriage.to_f + record.loading.to_f) - before_cl + staff.balance.to_f
      staff.save!

      carriage_salary = record.salary_details.find_by(comment: 'Carriage')
      if carriage_salary
        carriage_salary.staff = record.staff if record.staff && carriage_salary.staff != record.staff
        carriage_salary.product_id = first_product_id
        carriage_salary.update!(amount: record.carriage,
                                total_balance: staff.balance - record.loading.to_f,
                                quantity: record.purchase_sale_items_quantities)
      end

      loading_salary = record.salary_details.find_by(comment: 'Loading')
      if loading_salary
        loading_salary.staff = record.staff if record.staff && loading_salary.staff != record.staff
        loading_salary.product_id = first_product_id
        loading_salary.update!(amount: record.loading, total_balance: staff.balance)
      end
    elsif record.staff.present?
      # No salary details yet but a staff is now attached: build them.
      build_carriage_loading_salary_details(record)
    end
  end

  # ---- stock on update -------------------------------------------------
  #
  # Lines the edit added or removed moved stock through their own create /
  # destroy callbacks. A line that was there before and still is gets its stock
  # (and, on a purchase, weighted cost) corrected by restock_for_edit.
  #
  # This replaces four ported re-averaging loops keyed by product_id, which
  # missed item lines entirely (a sales invoice is all item lines), and
  # corrected a product again after the callbacks had already moved it — so
  # replacing a line, or two lines of one product, double-counted the stock.

  def restock_edited_lines(record, before_lines)
    record.line_items.reload.each do |line|
      before = before_lines[line.id]
      line.restock_for_edit(before) if before
    end
  end

  # ---- warranty serials -------------------------------------------------

  # One row per serial (Warranties In / Out) for the warranty pages. Each warranty
  # row syncs its own serials as it saves, but inside the nested save its
  # voucher's lines may not be written yet, and an edit of only the date, the
  # party or a price saves no warranty row at all. Once the voucher is saved,
  # its rows are brought up to date from it.
  def sync_warranty_serials(record)
    WarrantySerials.sync_voucher(record)
  end

  # ---- MobileShop serial lists ------------------------------------------

  # MobileShop keeps each product's in-stock serials in products.warranty_list:
  # the sale form's serial picker offers them, and SerialStock counts them as
  # in stock. Rebuilt from every live voucher's warranty rows
  # (SerialStock.stock_list) -- in on a purchase or a sale return, out on a
  # sale, a purchase return or a supplier-side Damage / Settlement. It was
  # purchases less sales alone, so a sale return never put its serials back and
  # a purchase return never took them away, and archiving or restoring a
  # voucher left the list as it was.
  #
  # also: more product ids, e.g. the ones an edit took off the voucher.
  def reconcile_mobile_shop_warranties(record, also: [])
    reconcile_serial_lists(voucher_serial_product_ids(record) | also)
  end

  # For the destroy actions, which collect the products before archiving.
  def reconcile_single_product_warranty(product)
    reconcile_serial_lists([product&.id])
  end

  def reconcile_serial_lists(product_ids)
    return unless pos_setting_sys_type == 'MobileShop'

    Product.where(id: product_ids.compact.uniq).find_each do |product|
      list = SerialStock.stock_list(product.id).join("\r\n")
      product.update(warranty_list: list) unless product.warranty_list.to_s == list
    end
  end

  # The products a voucher's serials sit under: its lines' and its warranty rows'.
  def voucher_serial_product_ids(record)
    ids = record.line_items.map(&:product_id)
    ids += record.product_warranties.map(&:product_id) if record.respond_to?(:product_warranties)
    ids.compact.uniq
  end

  # ---- salesman link (legacy: set purchase_id on the linked sale) ------

  def link_salesman_purchase(record)
    return unless pos_setting_sys_type == 'SaleMan'

    sale_id = params.dig(@param_key.to_sym, :sale_id) || params[:sale_id]
    Sale.find_by(id: sale_id)&.update(purchase_id: record.id) if sale_id.present?
  end

  # ---- jobs ------------------------------------------------------------

  # The party, account and staff to recompute, and cash in hand with them,
  # queued once the action has committed (QueuesBalanceJobs). Cash in hand used
  # to follow a create or restore only, not an edit or archive.
  #
  # previous: the party / account / staff the voucher had before an edit. When
  # the edit moved it to another one, the old one is recomputed too; only the
  # new one used to be, so the old party kept the voucher in its running
  # balances and the old account kept the payment in its amount.
  #
  # bill_account: the Sale / Purchase account (#bill_account_id) as well. An
  # edit, archive or restore changes a bill that the later ones on that account
  # are counted from. A create does not: its bill is the newest, and gets its
  # running balance from Payment#modify_account_balance.
  def enqueue_balance_jobs(record, previous: {}, bill_account: true)
    ids = ->(key) { [previous[key], record.public_send(key)] }
    account_ids = ids.call(:account_id)
    account_ids << record.bill_account_id if bill_account
    queue_balance_jobs(sys_user_ids: ids.call(:sys_user_id), account_ids: account_ids,
                       staff_ids: ids.call(:staff_id))
  end

  # ---- SMS -------------------------------------------------------------

  # Customer SMS, as the legacy sale sent it: the invoice template when money
  # was received, and the "fine" template when this is not the first voucher
  # billed against the same order. Sale-side invoices only (legacy texted no
  # supplier).
  def maybe_send_sms(record, action)
    # Invoices only: the templates speak of an invoice, not a damage claim.
    return unless %w[Sale SaleReturn].include?(@model_name)
    return unless @pos_setting&.sms_templates.present?

    templates = @pos_setting.sms_templates
    phone = record.sys_user&.contact&.phone_with_comma
    prefix = action == :create ? 'new' : 'update'

    invoice = templates["#{prefix}_invoice"]
    send_sms(phone, invoice, '', '') if invoice.present? && record.amount.to_f > 0

    fine = templates["#{prefix}_fine"]
    return if fine.blank? || record.order.blank? || record.line_items.none?

    send_sms(phone, fine, '', '') if record.class.where(order_id: record.order_id).count > 1
  end
end
