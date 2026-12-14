# frozen_string_literal: true

# Shared base for the four cold-storage documents:
#
#   OrderInward         "Inward without Racking"   gate entry
#   ColdStorageInward   "Inward with Racking"      storage receipt
#   OrderOutward        "Outward without Racking"  gate pass
#   ColdStorageOutward  "Outward with Racking"     storage issue
#
# Each subclass only declares its model in #set_basic_data and its permitted
# params. Everything below is generic and drives off @model_name/@table_name,
# matching the other v2 modules.
#
# Views live in app/views/v2/coldstorage/<table_name>/ and resolve through the
# controller ancestry: V2::Coldstorage::XController -> V2::Zerobase::XController
# -> this class.
class V2::Zerobase::InwardOutwardBaseController < ApplicationController
  include PdfCsvGeneralMethod

  before_action :check_access
  before_action :end_of_day_for_to_date, only: %i[index]
  before_action :set_per_page_pagination, only: %i[index]
  before_action :set_basic_data
  # set_model_object first: set_form_data needs the record to guarantee its
  # currently-linked gate entry is present in the source select.
  before_action :set_model_object, only: %i[show edit update destroy]
  before_action :set_form_data, only: %i[index new edit create update]

  require 'tempfile'
  require 'csv'

  def index
    model = @model_name.constantize

    @q = model.includes(index_includes).ransack(params[:q])
    @deleted = model.only_deleted.ransack(params[:d], search_key: :d)
    @q.sorts = 'id desc' if @q.sorts.empty?
    @deleted.sorts = 'id desc' if @deleted.sorts.empty?

    @options_for_select = model.order(id: :desc).limit(500)
    @options_for_archive_select = model.only_deleted

    @model_listing = @q.result.distinct.page(params[:page]).per(@custom_pagination)
    @deleted_data = @deleted.result.distinct.page(params[:page]).per(@custom_pagination)
    @model_listing_total = @q.result.distinct.count
    @deleted_total = @deleted.result.distinct.count

    assign_totals(@q.result)

    @csv_templates = CsvTemplate.where(table_name: @table_name)
    @pdf_templates = PdfTemplate.where(table_name: @table_name)
    @reports = Report.where(report_model: @table_name)

    if exporting?
      @pdf_export_as_json_options = pdf_json_options
      prepare_export!
      return if export_empty?

      download_csv_file(table_name: @table_name, method_name: 'index', controller_name: "#{@table_name}_controller") if request[:csv].present?
      download_pdf_file(table_name: @table_name, method_name: params[:pdf] == 'show' ? 'show' : 'index',
                        controller_name: "#{@table_name}_controller") if params[:pdf].present?
      return
    end
    export_data(@model_name) if params[:export_data].present?

    load_generated_files
  end

  def show
    @versions = PaperTrail::Version
                .where(item_type: @model_name, item_id: @model_object.id)
                .order(created_at: :desc).limit(20)
    @user_list = User.where(id: @versions.pluck(:whodunnit).uniq.compact).pluck(:id, :name).to_h
  end

  def new
    @model_object = @model_name.constantize.new
    @model_object.line_items.build
    @model_object.account_id ||= current_user.user_account
    prefill_from_source
  end

  def edit; end

  def create
    @model_object = @model_name.constantize.new(model_object_params)
    # Legacy stamps the operator onto the document; the Creator filter and the
    # "EDate/Bill" column both read it, so a v2-created document has to carry it
    # too or it drops out of those views.
    @model_object.user_name = current_user.name if @model_object.respond_to?(:user_name=)

    begin
      @model_object.save!
      PaymentBalanceJob.set(wait: 1.minute).perform_later(current_user.superAdmin.company_type)
      respond_to do |format|
        format.html { redirect_to index_path, notice: "#{document_label} was successfully created." }
        format.json { render :show, status: :created, location: @model_object }
      end
    rescue ActiveRecord::RecordInvalid
      respond_to do |format|
        format.js { render :create_error }
        format.html { render :new, alert: @model_object.errors.full_messages.join(', ') }
      end
    end
  end

  def update
    @model_object.update!(model_object_params)
    refresh_balances

    respond_to do |format|
      format.html { redirect_to index_path, notice: "#{document_label} was successfully updated." }
      format.json { render :show, status: :ok, location: @model_object }
    end
  rescue ActiveRecord::RecordInvalid
    respond_to do |format|
      format.js { render :update_error }
      format.html { render :edit, alert: @model_object.errors.full_messages.join(', ') }
    end
  end

  def destroy
    @model_object.destroy! unless @model_object.deleted?
    refresh_balances

    respond_to do |format|
      flash.now[:notice] = "#{document_label} was successfully deleted."
      format.js
      format.html { redirect_to index_path, notice: "#{document_label} was successfully deleted." }
      format.json { head :no_content }
    end
  end

  def restore
    @model_object = @model_name.constantize.only_deleted.find(params[:id])
    @model_object.restore!(recursive: true)

    respond_to do |format|
      flash.now[:notice] = "#{document_label} was successfully restored."
      format.js
      format.html { redirect_to index_path, notice: "#{document_label} was successfully restored." }
    end
  end

  def really_destroy
    @model_object = @model_name.constantize.only_deleted.find(params[:id])
    @model_object.really_destroy!

    respond_to do |format|
      flash.now[:notice] = "#{document_label} was deleted permanently."
      format.js
      format.html { redirect_to index_path, notice: "#{document_label} was deleted permanently." }
    end
  end

  # Remaining stock for a lot, so the outward form can stop an operator issuing
  # more than is held. Replaces the four near-identical legacy endpoints
  # (get_outward_stock_data / get_outward_storage_stock_data / ...).
  def lot_stock
    stock = ColdStorageBalance.remaining_for(
      sys_user_id: params[:party_id], product_id: params[:product_id],
      marka: params[:marka_no], challan_no: params[:challan_no]
    )
    render json: { stock: stock }
  end

  # Cascading selects on the outward forms: party -> product -> marka -> challan.
  def lot_options
    render json: lot_options_payload
  end

  private

  # Default cascade, shared by both outward documents -- it only ever reads
  # cold-storage receipts, so which document is asking makes no difference.
  # OrderInwards overrides it; its selects cascade the other way.
  def lot_options_payload
    case params[:step]
    when 'products'
      product_ids = ColdStorageInwardItem
                    .joins(:cold_storage_inward)
                    .where(cold_storage_inwards: { sys_user_id: params[:party_id] })
                    .distinct.pluck(:product_id)
      Product.where(id: product_ids).select(:id, :title, :code)
    when 'markas'
      lots_with_stock(:marka)
    when 'challans'
      lots_with_stock(:challan_no)
    else
      []
    end
  end

  # Distinct values of `column` for the party/product, dropping lots that are
  # fully issued. Replaces the legacy get_outward_marka_data /
  # get_outward_challan_data loops.
  def lots_with_stock(column)
    scope = ColdStorageInwardItem
            .joins(:cold_storage_inward)
            .where(cold_storage_inwards: { sys_user_id: params[:party_id] },
                   product_id: params[:product_id])
    scope = scope.where(marka: params[:marka_id]) if column == :challan_no

    scope.distinct.pluck(column).compact.filter_map do |value|
      marka = column == :marka ? value : params[:marka_id]
      challan_no = column == :challan_no ? value : nil
      next if stock_for(marka, challan_no).zero?

      # The legacy challan dropdown showed the receipt date alongside the number.
      column == :challan_no ? [value, "(#{received_on(marka, value)})"] : value
    end
  end

  # Stock still held. With no challan this answers "does this marka hold
  # anything at all", summing across all of its challans.
  def stock_for(marka, challan_no)
    in_scope = ColdStorageInwardItem
               .joins(:cold_storage_inward)
               .where(cold_storage_inwards: { sys_user_id: params[:party_id] },
                      product_id: params[:product_id], marka: marka)
    out_scope = ColdStorageOutwardItem
                .joins(:cold_storage_outward)
                .where(cold_storage_outwards: { sys_user_id: params[:party_id] },
                       product_id: params[:product_id], marka: marka)
    if challan_no.present?
      in_scope = in_scope.where(challan_no: challan_no)
      out_scope = out_scope.where(challan_no: challan_no)
    end

    in_scope.sum(:stock_qty).to_f - out_scope.sum(:stock_qty).to_f
  end

  def received_on(marka, challan_no)
    ColdStorageInward
      .joins(:cold_storage_inward_items)
      .where(sys_user_id: params[:party_id],
             cold_storage_inward_items: { product_id: params[:product_id], marka: marka, challan_no: challan_no })
      .minimum(:created_at)&.to_date
  end

  # --- subclass hooks ------------------------------------------------------

  def index_includes
    [:sys_user, :account]
  end

  # Columns the seeded PdfTemplates read off each line item.
  def pdf_item_columns
    %i[id product_id quantity marka challan_no]
  end

  def pdf_json_options
    {
      include: {
        sys_user: { only: %i[id name code] },
        account: { only: %i[id title] },
        :"#{@object_name}_items" => {
          only: pdf_item_columns,
          include: { product: { only: %i[id title code] } }
        }
      }
    }
  end

  # Subclasses compute their totals here and assign @stat_groups -- the tabbed
  # tile panels above the list, in the shape the v2 leads dashboard uses.
  def assign_totals(_scope); end

  # Themes available on .follow-up-record-tile (see common.scss); breakdown
  # tabs cycle through them so each tile reads as a distinct slice.
  TILE_THEMES = %w[all future today complete past].freeze

  def stat_tile(title, hint:, count:, icon:, theme:, path: nil, exact: nil)
    { title: title, hint: hint, count: count, icon: icon, theme: theme, path: path, exact: exact }
  end

  def formatted(value)
    helpers.number_with_delimiter(value.to_i)
  end

  # Tile counts sit in a narrow column. Legacy cold-storage data carries a few
  # absurd rent values (one row has rent_pandri = 45,121,200,000,000), and
  # number_with_delimiter renders those as "9.7e+15" -- scientific notation that
  # is both unreadable and wide enough to break the tile. Format compactly above
  # a million; the tile keeps the exact figure in its tooltip.
  def quantity(value)
    number = decimal(value)
    return helpers.number_with_precision(number, precision: 2, delimiter: ',',
                                         strip_insignificant_zeros: true) if number.abs < 1_000_000

    divisor, suffix = [[1_000_000_000_000, 'T'], [1_000_000_000, 'B'], [1_000_000, 'M']]
                      .find { |threshold, _| number.abs >= threshold }
    "#{helpers.number_with_precision(number / divisor, precision: 1, strip_insignificant_zeros: true)}#{suffix}"
  end

  # Exact value for the tooltip, always delimited rather than exponential.
  def exact_quantity(value)
    helpers.number_with_precision(decimal(value), precision: 2, delimiter: ',',
                                                  strip_insignificant_zeros: true)
  end

  def decimal(value)
    BigDecimal(value.to_f.to_s)
  rescue ArgumentError, TypeError
    BigDecimal(0)
  end

  def cycled_theme(index)
    TILE_THEMES[index % TILE_THEMES.size]
  end

  def prefill_from_source; end

  def document_label
    @model_name.underscore.humanize
  end

  # --- shared plumbing -----------------------------------------------------

  def set_model_object
    # with_deleted: acts_as_paranoid hides soft-deleted rows, so re-issuing a
    # DELETE for a row that is already gone raised RecordNotFound -> 404 ->
    # crm_scaffold.js fell back to a real form POST, whose html redirect stored a
    # session flash that then appeared on the next page load.
    @model_object = @model_name.constantize.with_deleted.find(params[:id])
  end

  def set_form_data
    @products = Product.all
    @accounts = Account.all
    @suppliers = SysUser.all
    @item_types = ItemType.all
    @items = Item.all
    @staffs = Staff.joins(:department).where('departments.active': true)
    @creators = creator_names
    @source_documents = source_documents unless action_name == 'index'
  end

  # The gate entry / gate pass a racked document is booked against. Legacy loads
  # every Order ever created into that select; cap it and make sure whatever is
  # already selected is in the list regardless of age.
  def source_documents
    return [] if source_model.blank?

    recent = source_model.order(id: :desc).limit(300).to_a
    selected = @model_object&.public_send(source_key) ||
               params.dig(@object_name, source_key) || params[source_key]
    return recent if selected.blank? || recent.any? { |row| row.id == selected.to_i }

    source_model.where(id: selected) + recent
  end

  # Overridden by the two racked documents.
  def source_model; end

  def source_key
    :"#{source_model.name.underscore}_id" if source_model.present?
  end

  # Options for the "Creator" filter, which only the racked documents carry.
  # Legacy plucked user_name off the whole shared table and uniq'd in Ruby;
  # scoped to the one document type and de-duplicated in the database instead.
  def creator_names
    model = @model_name.constantize
    return [] unless model.column_names.include?('user_name')

    model.where.not(user_name: [nil, '']).distinct.pluck(:user_name).sort
  end

  def index_path
    v2_route("v2_#{@pos_setting_sys_type_downcase}_#{@table_name}_path")
  end

  def exporting?
    params[:pdf].present? || request[:csv].present?
  end

  # A date input submits "2026-01-01", which Ransack casts to midnight -- so
  # picking it as the To date silently drops everything recorded during that
  # day (65 receipts on 1 Jan alone). Push a bare date to the end of its day.
  def end_of_day_for_to_date
    %i[q d].each do |key|
      value = params.dig(key, :created_at_lteq)
      next if value.blank? || value.to_s.include?(':')

      params[key][:created_at_lteq] = "#{value} 23:59:59"
    end
    split_id_search
  end

  # Legacy lets an operator paste several voucher numbers at once, separated by
  # commas or spaces. Ransack needs them as an array.
  def split_id_search
    %i[q d].each do |key|
      value = params.dig(key, :id_in)
      next if value.blank? || value.is_a?(Array)

      params[key][:id_in] = value.to_s.split(/[,\s]+/).map(&:strip).reject(&:blank?)
    end
  end

  # Both exporters prefer @sorted_data over the raw ransack result, so applying
  # the chosen Report's filter here is what makes the "Download Report" menu
  # produce different output per report rather than the same full dump.
  def prepare_export!
    report = Report.find_by(id: params[:report]) if params[:report].present?
    scope = @q.result.distinct
    scope = apply_report_variant(scope, report) if report.present?

    @sorted_data = scope
    @export_total = scope.count
  end

  # Subclasses translate Report#extra_json["variant"] into a scope.
  def apply_report_variant(scope, _report)
    scope
  end

  # PdfExportService and CsvExportService both fall back to the unfiltered
  # ransack result when `@sorted_data.present?` is false -- and an empty
  # relation IS blank. So a report that legitimately matches nothing would
  # silently export the ENTIRE table instead. Stop before reaching them.
  def export_empty?
    return false if @export_total.positive?

    redirect_back fallback_location: index_path,
                  alert: 'No records match this report and the current filters, so nothing was exported.'
    true
  end

  def refresh_balances
    company_type = current_user.superAdmin.company_type
    UserLedgerBookJob.perform_later(company_type, @model_object.sys_user_id)
    AccountPaymentJob.perform_later(company_type, @model_object.account_id)
  end

  def load_generated_files
    @company_type = super_admin_company_name
    pdfs = export_file_paths(:pdf, "#{@table_name}_controller")
    csvs = export_file_paths(:csv, "#{@table_name}_controller")
    @all_files = (pdfs + csvs).sort_by { |path| File.mtime(path) }.reverse.map { |path| File.basename(path) }
  end

  # Cold storage is a new module, so no user_permissions row exists for it yet.
  # The check_can_* helpers call methods directly on the permission object, so a
  # nil would 500 every request -- fall back to the orders permission the cold
  # store already grants, then to a permissive default.
  DEFAULT_PERMISSION = Struct.new(
    :id, :can_create, :can_update, :can_read, :can_delete, :can_accessed,
    :is_hidden, :can_download_pdf, :can_download_csv, :can_send_email, :can_import_export
  ).new(nil, true, true, true, true, true, false, true, true, true, true).freeze

  def check_access
    return if current_user.blank?

    @all_permissions ||= User.eager_load(:user_permissions).find(current_user.id).user_permissions
    @module_permission = permission_for(controller_name) ||
                         permission_for('orders') ||
                         DEFAULT_PERMISSION

    return unless check_is_hidden(@module_permission)

    redirect_to dashboard_path, alert: 'Your system does not have this module'
  end

  def permission_for(name)
    @all_permissions.select(
      :id, :can_create, :can_update, :can_read, :can_delete, :can_accessed,
      :is_hidden, :can_download_pdf, :can_download_csv, :can_send_email, :can_import_export
    ).find_by(module: name)
  end
end
