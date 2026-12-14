# frozen_string_literal: true

# Pos purchase controller (v2) — fully standalone.
# No inheritance from other controllers; the full CRUD body is inline.
# Shared create/update side-effects live in the VoucherPersistence concern.
class V2::Pos::PurchaseReturnsController < ApplicationController
  # The list, its totals and exports read only the user's history (HistoryAccess).
  reads_within_history only: :index
  include PdfCsvGeneralMethod
  include V2::Pos::AccountsHelper
  include VoucherPersistence
  include ReturnLimitLookup
  include VoucherListExport
  include VoucherListReports
  include DepositsForVoucher

  prepend_view_path Rails.root.join('app/views/v2/pos/purchase_returns')

  before_action :check_access
  before_action :set_per_page_pagination, only: %i[index]
  before_action :set_basic_data
  before_action :set_model_object, only: %i[show edit update destroy dynamic_pdf]
  # A document of a branch the user may not use is refused (BranchAccess).
  before_action :ensure_branch_access, only: %i[show edit update destroy dynamic_pdf]
  # One dated before the user's history limit is refused (HistoryAccess).
  before_action :ensure_history_access, only: %i[show edit update destroy dynamic_pdf]
  before_action :load_deposits, only: %i[show edit]

  require 'tempfile'
  require 'csv'

  def index
    @options_for_select         = @model_name.constantize.all
    @options_for_archive_select = @model_name.constantize.only_deleted if @model_name.constantize.respond_to?(:only_deleted)
    @options_for_kind_select    = @model_name.constantize.kinds

    scope = @model_name.constantize
    scope = scope.where(id: @account_ids) if @account_ids.present?
    # Export PDF of the rows ticked on the list (?list_report=bulk with ?ids=):
    # just those returns' invoices.
    scope = scope.where(id: selected_voucher_ids) if selected_voucher_ids.any?
    # A Product / Item search lists each return once (LineSearch).
    @q = LineSearch.ransack(scope.in_branches(Current.branch_ids).order('id desc'), params[:q], line_items_assoc)

    if @model_name.constantize.respond_to?(:only_deleted)
      @deleted = LineSearch.ransack(@model_name.constantize.only_deleted.in_branches(Current.branch_ids),
                                    params[:d], line_items_assoc)
      @deleted.sorts = 'id desc' if @q.sorts.empty? && @q.result.any?
      @deleted_data  = @deleted.result.page(params[:page]).per(@custom_pagination)
      @deleted_total = @deleted.result.count
    else
      @deleted_data  = @model_name.constantize.none.page(params[:page]).per(@custom_pagination)
      @deleted_total = 0
    end

    # Newest first by date, not id: the legacy invoices copied in by
    # VoucherSplit::Backfill took ids after the invoices already made here.
    @q.sorts = ['created_at desc', 'id desc'] if @q.sorts.empty? && @q.result.any?
    @model_listing       = @q.result.page(params[:page]).per(@custom_pagination)
    @model_listing_total = @q.result.count

    # Footer totals over the full filtered result (parity with legacy purchase index).
    @total_bil = @q.result.sum(:total_bill).to_f
    @total_dis = @q.result.sum(:discount_price).to_f
    @total_vat = @q.result.sum(:vat).to_f
    @total_am  = @q.result.sum(:amount).to_f
    @total_quantity = voucher_total_quantity(@q.result)
    # Payments made towards a return after it was saved (DepositsForVoucher).
    load_deposit_index_totals(@model_listing, @q.result)
    # Export PDF's invoices, one per return (VoucherListReports bulk).
    return if render_voucher_list_report(@q.result)

    set_index_filter_collections

    @csv_templates = CsvTemplate.where(table_name: @table_name)
    @pdf_templates = PdfTemplate.where(table_name: @table_name)
    @reports       = Report.where(report_model: @table_name)

    download_voucher_list_csv if request[:csv].present?
    download_voucher_list_pdf if params[:pdf].present?
    export_file if params[:export_data].present?

    @company_type = super_admin_company_name
    pdf_paths = export_file_paths(:pdf, "#{@table_name}_controller")
    csv_paths = export_file_paths(:csv, "#{@table_name}_controller")
    @all_files = (pdf_paths + csv_paths).sort_by { |path| File.mtime(path) }.reverse.map { |path| File.basename(path) }
  end


  def show
    return render_voucher_invoice if params[:pdf].present?

    @versions = PaperTrail::Version
                .where(item_type: @model_name, item_id: @model_object.id)
                .order(created_at: :desc)
                .limit(20)

    user_ids = @versions.pluck(:whodunnit).uniq.compact
    @user_list = User.where(id: user_ids).pluck(:id, :name).to_h
  end

  def new
    remember_voucher_return_url
    klass                     = @model_name.constantize
    @model_object             = klass.new(order_id: params[:order_id], sys_user_id: params[:sys_user_id])
    @options_for_kind_select  = klass.kinds

    if params[:duplicate].present? && params[:id].present?
      @model_object = duplicate_voucher(klass.find(params[:id]))
    elsif params[:order_id].present? && (order = voucher_order_class.find_by(id: params[:order_id]))
      inherit_branch(@model_object, order)
      build_line_items_from_order(order) unless order_already_billed?(order)
    elsif params[:return_id].present?
      build_return_line_items(Purchase.find_by(id: params[:return_id]).tap { |source| inherit_branch(@model_object, source) })
    elsif (source_id = params[:source_id]).present?
      inherit_branch(@model_object, Purchase.find_by(id: source_id))
      Purchase.find_by(id: source_id)&.purchase_items&.each do |li|
        @model_object.send(line_items_assoc).build(
          product_id: li.product_id, item_id: li.item_id, quantity: li.quantity,
          cost_price: li.cost_price, sale_price: li.sale_price, size_12: li.size_12, size_13: li.size_13,
          purchase_sale_type: 'Return_type'
        )
      end
    else
      @model_object.send(line_items_assoc).build(purchase_sale_type: 'Return_type')
    end

    prepare_new_voucher(@model_object)
    set_form_collections
  end

  def edit
    @options_for_kind_select = @model_name.constantize.kinds
    set_form_collections
  end

  def create
    @model_object = @model_name.constantize.new(model_object_params)
    @model_object.kind = default_voucher_kind if @model_object.kind.blank?
    stamp_new_voucher(@model_object)
    @model_object.require_serials = true if @model_object.respond_to?(:require_serials=)
    @model_object.check_return_limit = true
    begin
      ActiveRecord::Base.transaction do
        @model_object.save!
        after_voucher_create(@model_object)
      end
      respond_to do |format|
        if params[:commit] == 'Save with Print'
          format.html { redirect_to v2_route("v2_#{@pos_setting_sys_type_downcase}_#{@table_name.singularize}_path", @model_object, pdf: true, print: true) }
        else
          format.html { redirect_to(session.delete(:redirect_url) || send("v2_#{@pos_setting_sys_type_downcase}_#{@table_name}_url"), notice: "#{@model_name.underscore.humanize} was successfully created.") }
        end
        format.json { render :show, status: :created, location: @model_object }
      end
    rescue ActiveRecord::RecordInvalid
      set_form_collections
      respond_to do |format|
        format.js   { render :create_error }
        format.html { redirect_to send("v2_#{@pos_setting_sys_type_downcase}_#{@table_name}_path"), alert: @model_object.errors.full_messages.join(", ") }
      end
    end
  end

  def update
    snapshot = voucher_update_snapshot(@model_object)
    @model_object.require_serials = true if @model_object.respond_to?(:require_serials=)
    @model_object.check_return_limit = true
    deposits_touched = nil
    ActiveRecord::Base.transaction do
      @model_object.update!(model_object_params)
      after_voucher_update(@model_object, snapshot)
      deposits_touched = apply_deposit_edits!(@model_object)
    end
    enqueue_deposit_jobs(deposits_touched)
    respond_to do |format|
      if params[:commit] == 'Save with Print'
        format.html { redirect_to v2_route("v2_#{@pos_setting_sys_type_downcase}_#{@table_name.singularize}_path", @model_object, pdf: true, print: true) }
      else
        format.html { redirect_to(v2_route("v2_#{@pos_setting_sys_type_downcase}_#{@table_name}_url"), notice: "#{@model_name.underscore.humanize} was successfully updated.") }
      end
      format.json { render :show, status: :ok, location: @model_object }
    end
  rescue ActiveRecord::RecordInvalid
    set_form_collections
    respond_to do |format|
      format.js   { render :update_error }
      format.html { redirect_to send("v2_#{@pos_setting_sys_type_downcase}_#{@table_name}_path"), alert: @model_object.errors.full_messages.join(", ") }
    end
  end

  def destroy
    products = Product.where(id: @model_object.line_items.pluck(:product_id))

    @model_object.destroy!
    @model_listing = @model_name.constantize.all

    products.each { |product| reconcile_single_product_warranty(product) } if pos_setting_sys_type == 'MobileShop'
    enqueue_balance_jobs(@model_object)

    respond_to do |format|
      flash.now[:notice] = "#{@model_name.underscore.humanize} was successfully Deleted."
      format.js
      format.html { redirect_to send("v2_#{@pos_setting_sys_type_downcase}_#{@table_name}_url"), notice: "#{@model_name.underscore.humanize} was successfully Deleted." }
      format.json { render :show, status: :ok, location: @model_object }
    end
  rescue ActiveRecord::RecordInvalid, ActiveRecord::RecordNotDestroyed
    respond_to do |format|
      flash.now[:alert] = @model_object.errors.full_messages.join(", ")
      format.js   { render :update_error }
      format.html { redirect_to send("v2_#{@pos_setting_sys_type_downcase}_#{@table_name}_path"), alert: @model_object.errors.full_messages.join(", ") }
    end
  end

  def restore
    @model_object = @model_name.constantize.only_deleted.find(params[:id])
    return refuse_branch_access unless @model_object.in_allowed_branch?
    return refuse_history_access unless @model_object.within_history?
    restore_voucher(@model_object)
    respond_to do |format|
      flash.now[:notice] = "#{@model_name.underscore.humanize} was successfully Restored."
      format.js
      format.html { redirect_to send("v2_#{@pos_setting_sys_type_downcase}_#{@table_name}_url") }
    end
  rescue VoucherPersistence::RestoreRefused => e
    @restore_refused = true
    respond_to do |format|
      flash.now[:alert] = e.message
      format.js
      format.html { redirect_to v2_route("v2_#{@pos_setting_sys_type_downcase}_#{@table_name}_url"), alert: e.message }
    end
  end

  def really_destroy
    @model_object = @model_name.constantize.only_deleted.find(params[:id])
    return refuse_branch_access unless @model_object.in_allowed_branch?
    return refuse_history_access unless @model_object.within_history?
    @model_object.really_destroy!
    respond_to do |format|
      flash.now[:notice] = "#{@model_name.underscore.humanize} was deleted permanently."
      format.js
      format.html { redirect_to send("v2_#{@pos_setting_sys_type_downcase}_#{@table_name}_url") }
    end
  end

  def day_out
    klass = @model_name.constantize
    range = Time.zone.now.beginning_of_day..Time.zone.now.end_of_day
    @daily_total = klass.where(created_at: range).sum(:total_bill).to_f
    @daily_paid  = klass.where(created_at: range).sum(:amount).to_f
    @daily_count = klass.where(created_at: range).count

    respond_to do |format|
      format.html
      format.pdf do
        render pdf: "#{@model_name}-day-out", layout: 'pdf.html', page_size: 'A8',
               margin_top: '0', margin_right: '0', margin_bottom: '0', margin_left: '0',
               encoding: "UTF-8", show_as_html: params[:debug].present?
      end
    end
  end

  def view_history
    @versions = PaperTrail::Version
                .where(item_type: @model_name)
                .order(created_at: :desc)
                .page(params[:page]).per(@custom_pagination || 25)
    # Only the documents within the user's history (HistoryAccess).
    @versions = within_history_versions(@versions, @model_name)
  end

  def dynamic_pdf
    request.format = 'pdf'
    respond_to do |format|
      format.pdf do
        render pdf: "#{@model_name}-#{@model_object.id}", layout: 'pdf.html', page_size: 'A4',
               encoding: "UTF-8", show_as_html: params[:debug].present?
      end
    end
  end

  def analytics
    redirect_to send("v2_#{@pos_setting_sys_type_downcase}_analytics_path", model: @model_name)
  end

  private

  def set_basic_data
  @table_name  = 'purchase_returns'
  @object_name = 'purchase_return'
  @model_name  = 'PurchaseReturn'
  @param_key   = 'purchase_return'
end

def line_items_assoc
  :purchase_return_items
end

def line_items_attributes_key
  :purchase_return_items_attributes
end

  def set_model_object
    @model_object = @model_name.constantize.find(params[:id])
  end

  def set_form_collections
    @suppliers     = SysUser.where(user_group: %w[Supplier Both Own])
    @customers     = SysUser.where(user_group: %w[Customer Both Salesman])
    @items         = Item.all
    @products      = Product.all
    @accounts      = Account.all
    @orders        = voucher_order_class.all
    @staffs        = Staff.all
    @expense_types = ExpenseType.all
  end

  def set_index_filter_collections
    @products  = Product.all
    @items     = Item.all
    @accounts  = Account.all
    @customers = SysUser.where(user_group: %w[Customer Supplier Both Salesman Own])
    @staffs    = Staff.respond_to?(:loader_active_staff) ? Staff.loader_active_staff : Staff.all
    @users     = @model_name.constantize.distinct.pluck(:user_name).compact_blank.sort
  end

  def order_already_billed?(order)
    order.delivered?
  end

  def build_line_items_from_order(order)
    order.order_items.each do |oi|
      @model_object.send(line_items_assoc).build(
        product_id: oi.product_id, item_id: oi.item_id, quantity: oi.quantity,
        marla: oi.marla, square_feet: oi.square_feet, cost_price: oi.cost_price, sale_price: oi.sale_price
      )
      @model_object.product_warranties.build(product_id: oi.product_id) if oi.product&.with_serial
    end
  end

  # Copies a source Purchase's line items into this return as Return_type,
  # defaulting the return kind from the purchase's kind (InWard => InwardReturn).
  # Each line opens with what is left to return of it (returnable_quantity), and
  # one with nothing left is left off. Opened for one serial (?serial=, see
  # single_return_serial) it carries that serial's line alone, one unit.
  def build_return_line_items(source)
    return unless source

    @model_object.sys_user_id = source.sys_user_id
    @model_object.purchase_id = source.id if @model_object.respond_to?(:purchase_id=)
    @model_object.kind        = source.kind.to_s == 'InWard' ? 'InwardReturn' : 'PurchaseReturn'
    left = returnable_left(source)
    serials = returnable_serials_of(source)
    single = single_return_serial(source, serials)
    units = single ? { single.first => 1 } : serial_units_left(serials)
    source.purchase_items.each do |li|
      next if single && li.product_id != single.first

      quantity = returnable_quantity(left, li)
      quantity &&= serial_capped_quantity(quantity, li, units)
      next unless quantity

      @model_object.send(line_items_assoc).build(
        product_id: li.product_id, item_id: li.item_id, quantity: quantity,
        marla: li.marla, square_feet: li.square_feet, cost_price: li.cost_price,
        sale_price: li.sale_price, purchase_sale_type: 'Return_type'
      )
    end
    build_return_serials(serials, single)
    pick_return_lines(single)
    nothing_left_to_return(source) if @model_object.send(line_items_assoc).empty?
  end

  def model_object_params
    voucher_params(params.require(@param_key).permit(*permitted_attributes))
  end

  def permitted_attributes
    [
      :sys_user_id, :kind, :total_bill, :amount, :discount_price,
      :status, :comment, :voucher_id, :created_at, :account_id,
      :carriage, :loading, :order_id, :staff_id, :bill_no, :user_name, :branch_id,
      :destination, :l_c, :g_d, :g_d_type, :g_d_date, :quantity,
      :dispatched_to, :despatch_date, :job_no, :reference_no,
      :company_name, :with_gst, :party_rent, :purchase_id, :sale_id, :purchase_return_id,
      :external_comments, :deposit_type, :vat, :vat_prct,
      :start_date, :end_date, :makkah_hotel, :madinah_hotel,
      { purchase_sale_images: [],
        line_items_attributes_key => permitted_line_item_attributes,
        expense_entries_attributes: %i[id expense_id amount comment status account_id expense_type_id expenseable_type expenseable_id _destroy],
        product_warranties_attributes: %i[id purchase_id sale_id purchase_return_id sale_return_id product_id serial unit_details created_at _destroy],
        follow_ups_attributes: %i[id reminder_type task_type task_type_id priority created_by assigned_to_id date comment followable_id followable_type _destroy] }
    ]
  end

  def permitted_line_item_attributes
    %i[
      id purchase_id sale_id purchase_return_id item_id product_id
      quantity cost_price sale_price status comment
      total_cost_price total_sale_price kind
      size_1 size_2 size_3 size_4 size_5 size_6 size_7
      size_8 size_9 size_10 size_11 size_12 size_13
      discount_price purchase_sale_type created_at expiry_date
      extra_expence extra_quantity gst gst_amount marla square_feet _destroy
    ]
  end

  def export_file
    export_data(@model_name)
  end
end
