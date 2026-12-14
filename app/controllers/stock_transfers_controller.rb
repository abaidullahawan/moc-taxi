# frozen_string_literal: true

# Stock transfers (/stock_transfers): stock moved from one branch to another
# (StockTransfer). Only with two or more branches; answers to the Stock
# transfers permission. A user moves stock out of their own branches, to any
# open branch, and sees the transfers that touch their branches.
#
#   index       the CRM list (CrmIndexTabs, ?tab=): All records and Archived
#               with their filters (q[...] / d[...]), Reports, Analytics,
#               Import / Export (export only), Logs, Templates, Related links.
#               Its exports, queued as every list's are, on the tenant's
#               stock_transfers templates (pdf_templates / csv_templates,
#               seeded; the Templates tab):
#                 ?pdf=index / ?csv=index   Download report and Export CSV, on
#                                           the list template a menu row names
#                                           (&template=<method_name>: 'index'
#                                           when none; the menu's rows are the
#                                           tenant's template rows, see
#                                           load_report_templates)
#                 ?pdf=show&ids=            Export PDF: each ticked transfer as
#                                           a document, one to a page
#               over the ticked rows (?ids=) or else the filtered list
#   new/create  books the move
#   show        one transfer, its lines and serials; ?print=1 its 'show'
#               template as a page that opens the print dialog
#   edit/update gives back what was booked and books the edit
#   destroy     archives it, giving the stock back
#   restore     moves the stock again, if the From branch still has it
#   bulk_destroy / bulk_restore / bulk_really_destroy
#               the ticked rows' Delete selected / Restore / Delete
#               permanently, each transfer through its own archive! /
#               restore_and_book! (the generic /bulk_delete_data would
#               destroy them without giving the stock back)
#   serial_check  the form's Serials box check
class StockTransfersController < ApplicationController
  include CrmIndexTabs

  before_action :check_access
  before_action :require_branches
  before_action :set_list_names
  before_action :set_per_page_pagination, only: :index
  before_action -> { refuse('You are not allowed to move stock.') unless check_can_create(@module_permission) },
                only: %i[new create]
  before_action -> { refuse('You are not allowed to change transfers.') unless check_can_update(@module_permission) },
                only: %i[edit update restore]
  before_action -> { refuse('You are not allowed to archive transfers.') unless check_can_delete(@module_permission) },
                only: :destroy
  before_action :set_transfer, only: %i[show edit update destroy]

  PRELOAD = [:from_branch, :to_branch, :created_by, { stock_transfer_items: %i[product item] }].freeze

  # What the PDF templates read of each transfer (data, as JSON).
  PDF_JSON = {
    only: %i[id code comment created_at from_branch_id to_branch_id],
    methods: %i[from_title to_title created_by_name],
    include: { stock_transfer_items: { only: %i[id quantity comment],
                                       methods: %i[stockable_title stockable_kind serial_titles serials_label] } }
  }.freeze

  def index
    # The old Archived link (?archived=1) opens the Archived tab.
    if params[:archived].present? && params[:tab].blank?
      return redirect_to stock_transfers_path(request.query_parameters.except('archived').merge('tab' => 'archived'))
    end

    load_tab_common_once
    return if handle_index_exports

    load_tab_data
  end

  def new
    @transfer = StockTransfer.new(from_branch_id: default_branch_id)
    # To starts on another branch: never the From one.
    @transfer.to_branch_id = Branch.choices.map(&:id).find { |id| !Branch.same?(id, @transfer.from_branch_id) }
    @transfer.stock_transfer_items.build
    load_choices
  end

  def create
    @transfer = StockTransfer.new(transfer_params.merge(created_by_id: current_user&.id))
    @transfer.save_and_book!
    redirect_to stock_transfer_path(@transfer), notice: "Stock moved to #{@transfer.to_branch&.title}."
  rescue ActiveRecord::RecordInvalid
    load_choices
    flash.now[:alert] = @transfer.errors.full_messages.to_sentence
    render :new, status: :unprocessable_entity
  end

  # The Serials box's check before the save makes the same one
  # (stock_transfer_form.js): the serials a line of product_id cannot move out
  # of from_branch_id, and why (SerialStock#check). The transfer being edited
  # (id) does not count against its own serials.
  def serial_check
    from = params[:from_branch_id].presence&.to_i
    from = nil unless from && allowed_branch_ids.include?(from)
    # A phone may be scanned by its IMEI 2, serial or EID: checked as its IMEI 1, which the
    # form swaps in (aliases), as products#serial_check does.
    serials = params[:serials].to_s.split(/\r?\n/)
    aliases = Imei.aliases(serials, params[:product_id])
    serials = serials.map { |s| aliases.fetch(s.strip.upcase, s) }
    stock = SerialStock.new(serials, voucher_type: 'StockTransfer', voucher_id: params[:id].presence, branch_id: from)
    render json: stock.check('stock_transfer', params[:product_id]).merge(aliases: aliases)
  end

  def show
    render_transfer_print if params[:print].present?
  end

  def edit
    load_choices
  end

  def update
    @transfer.update_and_rebook!(transfer_params)
    redirect_to stock_transfer_path(@transfer), notice: 'Transfer saved.'
  rescue ActiveRecord::RecordInvalid
    load_choices
    flash.now[:alert] = @transfer.errors.full_messages.to_sentence
    render :edit, status: :unprocessable_entity
  end

  def destroy
    @transfer.archive!
    redirect_to stock_transfers_path, notice: "Transfer ##{@transfer.id} archived: the stock is back in #{@transfer.from_branch&.title}."
  end

  def restore
    transfer = StockTransfer.only_deleted.find(params[:id])
    return refuse_branch_access unless transfer.in_allowed_branch?

    transfer.restore_and_book!
    redirect_to stock_transfer_path(transfer), notice: "Transfer ##{transfer.id} restored."
  rescue StockTransfer::Refused => e
    redirect_to stock_transfers_path(tab: 'archived'), alert: "Not restored — #{e.message}"
  end

  # ---- The ticked rows (crm_scaffold.js initBulkActions) ---------------------

  def bulk_destroy
    return bulk_refused('You are not allowed to archive transfers.') unless check_can_delete(@module_permission)

    bulk_transfer_action(StockTransfer.all, 'archived', &:archive!)
  end

  def bulk_restore
    return bulk_refused('You are not allowed to change transfers.') unless check_can_update(@module_permission)

    bulk_transfer_action(StockTransfer.only_deleted, 'restored', &:restore_and_book!)
  end

  # The stock went back when they were archived; this only removes the rows.
  def bulk_really_destroy
    return bulk_refused('You are not allowed to delete transfers.') unless check_can_delete(@module_permission)

    bulk_transfer_action(StockTransfer.only_deleted, 'deleted permanently', &:really_destroy!)
  end

  private

  def set_transfer
    @transfer = StockTransfer.find(params[:id])
    refuse_branch_access unless @transfer.in_allowed_branch?
  end

  # What the shared list partials (reports, templates, analytics, logs) read.
  def set_list_names
    @model_name  = 'StockTransfer'
    @table_name  = 'stock_transfers'
    @object_name = 'stock_transfer'
  end

  # ---- Index tabs (CrmIndexTabs) ---------------------------------------------

  # Both listings' searches and the counts the tab strip prints. Every tab
  # reads only the transfers touching the navbar's branch (or all of the
  # user's).
  def load_tab_common
    @q = StockTransfer.in_branches(Current.branch_ids).ransack(search_params(:q))
    @q.sorts = ['created_at desc', 'id desc'] if @q.sorts.empty?
    @deleted = StockTransfer.only_deleted.in_branches(Current.branch_ids).ransack(search_params(:d), search_key: :d)
    @deleted.sorts = ['deleted_at desc', 'id desc'] if @deleted.sorts.empty?

    @model_listing_total = @q.result.count
    @deleted_total = @deleted.result.count
  end

  def load_records_tab
    @model_listing = @q.result.preload(:from_branch, :to_branch, :created_by)
                       .page(params[:page]).per(@custom_pagination)
    load_listing_extras(@model_listing, @q)
    load_report_templates
  end

  # Download report's rows (shared/_crm_toolbar, as report_variants): the
  # tenant's list templates -- each PDF template method but 'show' (the
  # per-transfer print, Export PDF), titled as its row is on the Templates
  # tab. One row a method, its first: the row the export prints
  # (PdfExportService takes the first of a table + method). A CSV beside it
  # where a CSV template has the same method.
  def load_report_templates
    csv_methods = CsvTemplate.where(table_name: @table_name).distinct.pluck(:method_name)
    @report_templates = PdfTemplate.where(table_name: @table_name).where.not(method_name: 'show')
                                   .order(:id).to_a.uniq(&:method_name)
                                   .map { |row| { title: row.title, method: row.method_name, csv: csv_methods.include?(row.method_name) } }
  end

  def load_archived_tab
    @deleted_data = @deleted.result.preload(:from_branch, :to_branch, :created_by)
                            .page(params[:page]).per(@custom_pagination)
    load_listing_extras(@deleted_data, @deleted)
  end

  def load_reports_tab
    @reports = Report.where(report_model: @table_name)
  end

  def load_templates_tab
    @csv_templates = CsvTemplate.where(table_name: @table_name)
    @pdf_templates = PdfTemplate.where(table_name: @table_name)
  end

  # A page's lines as each transfer stands (archived ones keep the lines
  # archived with them), the quantity of every transfer the search matches,
  # and the filters' choices.
  def load_listing_extras(page, search)
    @lines_by_transfer = StockTransfer.lines_as_they_stand(StockTransfer.with_deleted.where(id: page.map(&:id)))
                                      .preload(:product, :item).order(:id).group_by(&:stock_transfer_id)
    @quantity_total = StockTransfer.lines_as_they_stand(search.result).sum(:quantity).to_f
    load_filter_choices
  end

  def load_filter_choices
    @branch_options = Branch.ordered.map { |branch| [branch.title, branch.id] }
    used = StockTransferItem.unscoped
    @product_options = Product.unscoped.where(id: used.where.not(product_id: nil).select(:product_id))
                              .order(:title).pluck(:title, :id)
    @item_options = Item.unscoped.where(id: used.where.not(item_id: nil).select(:item_id))
                        .order(:title).pluck(:title, :id)
    @user_options = User.where(id: StockTransfer.with_deleted.distinct.pluck(:created_by_id).compact)
                        .order(:name).pluck(:name, :id)
  end

  # The filter form's params, its dates as whole days in the app's zone
  # (Karachi): a bare "2026-11-01" read as UTC dropped the first five hours.
  def search_params(key)
    raw = params[key]
    raw = raw.respond_to?(:to_unsafe_h) ? raw.to_unsafe_h : (raw || {}).to_h
    raw = raw.stringify_keys
    { 'created_at_gteq' => :beginning_of_day, 'created_at_lteq' => :end_of_day }.each do |field, edge|
      next if raw[field].blank?

      time = Time.zone.parse(raw[field].to_s)
      time ? raw[field] = time.public_send(edge) : raw.delete(field)
    rescue ArgumentError
      raw.delete(field)
    end
    raw
  end

  # ---- Exports ---------------------------------------------------------------

  # ?pdf= / ?csv=: Download report, Export PDF, Export CSV and a transfer's
  # Download PDF, queued (download_pdf_file / download_csv_file) on the
  # tenant's stock_transfers templates, the method named by export_method.
  # true when it answered.
  def handle_index_exports
    if params[:pdf].present?
      return export_denied('PDFs') unless check_can_download_pdf(@module_permission)
      return export_untick_refused if export_method(:pdf) == 'show' && ExportSelection.ids(params).empty?

      download_transfers_pdf
    elsif params[:csv].present?
      return export_denied('CSVs') unless check_can_download_csv(@module_permission)

      download_transfers_csv
    end
    performed?
  end

  # 'show' (each transfer as a document; a row's CSV), else the list template
  # a Download report row names (&template=<method_name>, one the tenant has
  # for this kind), else 'index' (the Summary).
  def export_method(kind)
    return 'show' if params[kind] == 'show'

    method = params[:template].to_s
    return 'index' if method.blank? || method == 'show'

    model = kind == :pdf ? PdfTemplate : CsvTemplate
    model.where(table_name: @table_name, method_name: method).exists? ? method : 'index'
  end

  def export_denied(what)
    redirect_back fallback_location: stock_transfers_path, alert: "You are not allowed to download #{what} here."
    true
  end

  # Export PDF prints each transfer as a document: never the whole list.
  def export_untick_refused
    redirect_back fallback_location: stock_transfers_path, alert: 'Please tick some transfers first.'
    true
  end

  def download_transfers_pdf
    @pdf_export_as_json_options = PDF_JSON
    @pdf_export_preload = PRELOAD
    # 'period' and 'ticked' are for the list templates' head
    # (v2/zerobase/purchases/partials/_report_head).
    @pdf_export_extras = { 'period' => [params.dig(:q, :created_at_gteq), params.dig(:q, :created_at_lteq)],
                           'ticked' => ExportSelection.ids(params).any?,
                           'codes' => StockTransfer.codes_in_use? }
    download_pdf_file(table_name: @table_name, method_name: export_method(:pdf),
                      controller_name: "#{@table_name}_controller")
  end

  def download_transfers_csv
    method = export_method(:csv)
    return download_transfer_lines_csv if method == 'detailed'

    @csv_export_preload = PRELOAD
    download_csv_file(table_name: @table_name, method_name: method, controller_name: "#{@table_name}_controller")
  end

  # The 'detailed' CSV is a row per line, so its records are the lines of the
  # transfers the export covers (narrowed here: CsvExportService does not
  # narrow records it is given).
  def download_transfer_lines_csv
    transfers = ExportSelection.narrow(@q.result, params).unscope(:order).select(:id)
    lines = StockTransferItem.where(stock_transfer_id: transfers)
                             .preload(:product, :item, stock_transfer: %i[from_branch to_branch])
                             .order(:stock_transfer_id, :id)
    download_csv_file(table_name: @table_name, method_name: 'detailed', controller_name: "#{@table_name}_controller",
                      records: lines)
  end

  # show ?print=1: the tenant's 'show' template for this transfer, as a page
  # that opens the print dialog (print.html.erb) -- the same document its
  # Download PDF and the list's Export PDF print.
  def render_transfer_print
    number = @transfer.code.presence || "##{@transfer.id}"
    @pdf_document_title = "Stock transfer #{number} #{@transfer.created_at&.strftime('%d-%m-%Y')}"
    @print_template = PdfTemplate.find_by(table_name: @table_name, method_name: 'show')
    @print_data = StockTransfer.where(id: @transfer.id).preload(*PRELOAD).as_json(PDF_JSON)
    render :print, layout: false
  end

  # ---- Bulk actions ------------------------------------------------------------

  # Each ticked transfer of +scope+ (the user's branches only) through the
  # block, one at a time, so one refused does not stop the rest; answers what
  # crm_scaffold.js reads: the ids done, and the refusals as the message.
  def bulk_transfer_action(scope, done_word)
    done = []
    refusals = []
    scope.in_branches(Current.allowed_branch_ids).where(id: selected_ids).order(:id).each do |transfer|
      name = transfer.code.presence || "##{transfer.id}"
      refusal =
        if !transfer.in_allowed_branch?
          "Transfer #{name} is not in your branches."
        else
          begin
            yield transfer
            nil
          rescue StockTransfer::Refused, ActiveRecord::RecordInvalid => e
            "Transfer #{name} not #{done_word}: #{e.message.sub(/\AValidation failed: /, '')}"
          rescue ActiveRecord::ActiveRecordError => e
            Rails.logger.error("[stock transfers bulk] #{done_word} #{transfer.id}: #{e.class}: #{e.message}")
            "Transfer #{name} could not be #{done_word}."
          end
        end
      refusal ? refusals << refusal : done << transfer.id
    end

    summary = "#{done.size} #{'transfer'.pluralize(done.size)} #{done_word}." if done.any?
    message = [summary, *refusals].compact.join(' ')
    render json: { status: done.any? ? 'ok' : 'error', ids: done, refused: refusals.size,
                   message: message.presence || 'Nothing was selected.' }
  end

  def bulk_refused(message)
    render json: { status: 'error', ids: [], refused: 0, message: message }, status: :forbidden
  end

  # ids[] from the toolbar, or a comma-joined list.
  def selected_ids
    Array(params[:ids]).flat_map { |value| value.to_s.split(',') }.map(&:strip).grep(/\A\d+\z/).map(&:to_i).uniq
  end

  def transfer_params
    permitted = params.require(:stock_transfer).permit(
      :from_branch_id, :to_branch_id, :comment, :created_at,
      stock_transfer_items_attributes: %i[id product_id item_id quantity serial comment _destroy]
    )
    permitted.delete(:created_at) if permitted[:created_at].blank?
    permitted
  end

  def load_choices
    @products = Product.order(:title).to_a
    @items = Item.order(:title).to_a
    @branch_stocks = {
      'Product' => BranchStock.breakdowns(Product, @products.map(&:id)),
      'Item' => BranchStock.breakdowns(Item, @items.map(&:id))
    }.transform_values { |by_id| by_id.transform_values { |rows| rows.to_h { |branch, qty| [branch.id, qty] } } }
  end

  # Transfers need two branches and the tables.
  def require_branches
    return if Branch.available? && Branch.multiple?

    redirect_to(Branch.available? ? branches_path : dashboard_path,
                alert: 'Stock transfers need two or more active branches.')
  end

  def refuse(message)
    redirect_to stock_transfers_path, alert: message
  end
end
