# frozen_string_literal: true

# Damage / Settlement — the pages behind Sales → Damage / Settlement
# (SaleSettlementsController, customers) and Purchase → Damage / Settlement
# (PurchaseSettlementsController, suppliers). Both are the Settlement model;
# the subclass fixes the direction and everything else is here. Not routed
# itself.
#
# Built on the same voucher stack as purchases, sales invoices and returns: the
# shared list / form / detail templates (partials from v2/zerobase/settlements,
# via @voucher_view_dir) and VoucherPersistence for the ledger entry, payment,
# edit-safe stock, restore and printing. What a settlement posts is set out in
# Settlement and SettlementItem.
class V2::Pos::SettlementsController < ApplicationController
  # The list, its totals and exports read only the user's history (HistoryAccess).
  reads_within_history only: :index
  include PdfCsvGeneralMethod
  include V2::Pos::AccountsHelper
  include VoucherPersistence
  include DepositsForVoucher
  # The returnable figures and serial ticks returns show, for a Damage.
  include ReturnLimitLookup
  # The list's Download report (Summary / Detailed) and Export PDF (each
  # ticked voucher's print, one to a page), as the returns lists have them.
  include VoucherListExport
  include VoucherListReports

  before_action :check_access
  before_action :set_per_page_pagination, only: %i[index]
  before_action :set_basic_data
  before_action :set_model_object, only: %i[show edit update destroy]
  # A document of a branch the user may not use is refused (BranchAccess).
  before_action :ensure_branch_access, only: %i[show edit update destroy]
  # One dated before the user's history limit is refused (HistoryAccess).
  before_action :ensure_history_access, only: %i[show edit update destroy]
  # A Production voucher belongs to its Daily Production (Settlement::MANUAL_KINDS).
  before_action :send_production_to_its_run, only: %i[edit update destroy]
  before_action :load_deposits, only: %i[show edit]

  require 'csv'

  # How many invoices "Against invoice" lists, newest first: of every party on
  # the page, of the chosen one once picked (#related).
  SOURCE_INVOICE_LIMIT = 500

  def index
    scope = Settlement.where(direction: settlement_direction)
    # Export PDF of the rows ticked on the list (?list_report=bulk with ?ids=).
    scope = scope.where(id: selected_voucher_ids) if selected_voucher_ids.any?
    # Production vouchers are supplier side only.
    @options_for_kind_select = voucher_sale_side? ? Settlement.kinds.slice(*Settlement::MANUAL_KINDS) : Settlement.kinds

    # A Product / Item search lists each voucher once (LineSearch).
    @q = LineSearch.ransack(scope.in_branches(Current.branch_ids).order('id desc'), params[:q], line_items_assoc)
    @q.sorts = 'id desc' if @q.sorts.empty?
    @model_listing       = @q.result.page(params[:page]).per(@custom_pagination)
    @model_listing_total = @q.result.count

    @deleted       = LineSearch.ransack(Settlement.only_deleted.where(direction: settlement_direction).in_branches(Current.branch_ids),
                                        params[:d], line_items_assoc)
    @deleted_data  = @deleted.result.page(params[:page]).per(@custom_pagination)
    @deleted_total = @deleted.result.count

    @total_bil = @q.result.sum(:total_bill).to_f
    @total_dis = @q.result.sum(:discount_price).to_f
    @total_vat = @q.result.sum(:vat).to_f
    @total_am  = @q.result.sum(:amount).to_f
    @total_quantity = voucher_total_quantity(@q.result)
    # Payments made towards a settlement after it was saved (DepositsForVoucher).
    load_deposit_index_totals(@model_listing, @q.result)
    # Export PDF's prints, one per voucher (VoucherListReports bulk).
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
    @user_list = User.where(id: @versions.pluck(:whodunnit).uniq.compact).pluck(:id, :name).to_h
  end

  # ?source_id= settles against that invoice (a sale on the customer side, a
  # purchase on the supplier side): its party, the link to it and its lines,
  # for the user to cut down to what was damaged. ?duplicate=true&id= copies a
  # settlement.
  def new
    remember_voucher_return_url
    # No cash is the common case (the value is settled on account), so the
    # required cash field starts at 0 rather than empty.
    @model_object = Settlement.new(direction: settlement_direction, sys_user_id: params[:sys_user_id], amount: 0,
                                   kind: params[:kind].presence_in(Settlement::MANUAL_KINDS) || 'Damage')

    if params[:duplicate].present? && params[:id].present?
      original = settlement_scope.find(params[:id])
      return send_production_to_its_run(original) if original.kind_Production?

      @model_object = duplicate_voucher(original)
    elsif (source = source_invoice(params[:source_id]))
      inherit_branch(@model_object, source)
      settle_against(source)
    elsif @model_object.kind_Damage?
      @model_object.settlement_items.build
    end

    prepare_new_voucher(@model_object)
    set_form_collections
  end

  def edit
    set_form_collections
  end

  def create
    @model_object = Settlement.new(model_object_params)
    @model_object.direction = settlement_direction
    @model_object.kind = 'Damage' unless Settlement::MANUAL_KINDS.include?(@model_object.kind)
    stamp_new_voucher(@model_object)
    @model_object.require_serials = true
    @model_object.check_return_limit = true
    ActiveRecord::Base.transaction do
      @model_object.save!
      after_voucher_create(@model_object)
    end
    redirect_after_save('created')
  rescue ActiveRecord::RecordInvalid
    redirect_to v2_route("v2_#{@pos_setting_sys_type_downcase}_#{@table_name}_path"),
                alert: @model_object.errors.full_messages.join(', ')
  end

  def update
    snapshot = voucher_update_snapshot(@model_object)
    @model_object.require_serials = true
    @model_object.check_return_limit = true
    deposits_touched = nil
    ActiveRecord::Base.transaction do
      @model_object.update!(model_object_params)
      after_voucher_update(@model_object, snapshot)
      deposits_touched = apply_deposit_edits!(@model_object)
    end
    enqueue_deposit_jobs(deposits_touched)
    redirect_after_save('updated')
  rescue ActiveRecord::RecordInvalid
    redirect_to v2_route("v2_#{@pos_setting_sys_type_downcase}_#{@table_name}_path"),
                alert: @model_object.errors.full_messages.join(', ')
  end

  def destroy
    serial_products = voucher_serial_product_ids(@model_object)
    @model_object.destroy! unless @model_object.deleted?
    reconcile_serial_lists(serial_products)
    enqueue_balance_jobs(@model_object)

    respond_to do |format|
      flash.now[:notice] = "#{record_label} was successfully deleted."
      format.js
      format.html { redirect_to v2_route("v2_#{@pos_setting_sys_type_downcase}_#{@table_name}_url"), notice: "#{record_label} was successfully deleted." }
    end
  end

  # Refused (VoucherPersistence::RestoreRefused) when bringing a Damage back
  # would take back more than is left (VoucherReturnLimit), as a return's is.
  def restore
    @model_object = settlement_scope.only_deleted.find(params[:id])
    return refuse_branch_access unless @model_object.in_allowed_branch?
    return refuse_history_access unless @model_object.within_history?
    return send_production_to_its_run if @model_object.kind_Production?

    restore_voucher(@model_object)
    respond_to do |format|
      flash.now[:notice] = "#{record_label} was successfully restored."
      format.js
      format.html { redirect_to v2_route("v2_#{@pos_setting_sys_type_downcase}_#{@table_name}_url") }
    end
  rescue VoucherPersistence::RestoreRefused => e
    @restore_refused = true
    respond_to do |format|
      flash.now[:alert] = e.message
      format.js
      format.html { redirect_to v2_route("v2_#{@pos_setting_sys_type_downcase}_#{@table_name}_url"), alert: e.message }
    end
  end

  # GET <settlements>/related?sys_user_id=&source_id=: what the form's pickers
  # offer once a party (and an invoice) is chosen (settlement_related.js).
  #   invoices: the party's own invoices for "Against invoice" (null with no
  #             party: the page's list stands)
  #   keys:     the products / items the lines may name: those on the invoice,
  #             else those sold to / bought from the party
  #             (ReturnLimit#carried_keys; null with neither: every one)
  def related
    party = params[:sys_user_id].presence
    keys = ReturnLimit.new(Settlement, sys_user_id: party, source_id: params[:source_id],
                                       direction: settlement_direction).carried_keys
    invoices = if party
                 (voucher_sale_side? ? Sale : Purchase).includes(:sys_user).where(sys_user_id: party)
                                                       .order(id: :desc).limit(SOURCE_INVOICE_LIMIT)
                                                       .map { |invoice| helpers.settlement_invoice_option(invoice) }
               end
    render json: { keys: keys&.map { |key| ReturnLimit.key_param(key) }, invoices: invoices }
  end

  def really_destroy
    @model_object = settlement_scope.only_deleted.find(params[:id])
    return refuse_branch_access unless @model_object.in_allowed_branch?
    return refuse_history_access unless @model_object.within_history?
    return send_production_to_its_run if @model_object.kind_Production?

    @model_object.really_destroy!
    respond_to do |format|
      flash.now[:notice] = "#{record_label} was deleted permanently."
      format.js
      format.html { redirect_to v2_route("v2_#{@pos_setting_sys_type_downcase}_#{@table_name}_url") }
    end
  end

  private

  # A Production voucher is made and changed by its Daily Production only:
  # editing it here would take its lines out of step with the run, deleting it
  # would put the materials back while the run still used them. Edit opens the
  # run instead; the rest are refused with where to go.
  def send_production_to_its_run(record = @model_object)
    return unless record&.kind_Production?

    run = record.daily_production
    if action_name == 'edit' && run
      redirect_to edit_daily_production_path(run)
    else
      message = "Production voucher ##{record.id} is changed from its Daily Production" \
                "#{" ##{run.id}" if run} -- edit or delete the run instead."
      respond_to do |format|
        format.js { render js: "window.crmToast ? window.crmToast(#{message.to_json}, 'bad') : alert(#{message.to_json});" }
        format.html { redirect_to(run ? daily_production_path(run) : v2_route("v2_#{@pos_setting_sys_type_downcase}_#{@table_name}_url"), alert: message) }
      end
    end
  end

  # Subclasses: 'sale' or 'purchase'.
  def settlement_direction
    raise NotImplementedError, "#{self.class} must define #settlement_direction"
  end

  def set_basic_data
    @table_name       = "#{settlement_direction}_settlements"
    @object_name      = "#{settlement_direction}_settlement"
    @model_name       = 'Settlement'
    @param_key        = 'settlement'
    @voucher_view_dir = 'settlements'
  end

  def settlement_scope
    Settlement.where(direction: settlement_direction)
  end

  def set_model_object
    # with_deleted: re-issuing a DELETE for a row already archived must not 404
    # (see V2::Zerobase::PurchasesController#set_model_object).
    @model_object = settlement_scope.with_deleted.find(params[:id])
  end

  # VoucherPersistence keys the customer-side behaviour (ledger orientation,
  # carriage / loading wages) off this; the Settlement model name says nothing
  # about which side a settlement is on.
  def voucher_sale_side?
    settlement_direction == 'sale'
  end

  def voucher_return_record?
    false
  end

  def line_items_assoc
    :settlement_items
  end

  def voucher_print_template
    'v2/zerobase/settlements/print'
  end

  # VoucherListExport reads the side off the model name, which says nothing
  # about a settlement's; the invoice column is the one it was made against.
  def sale_side_export?
    voucher_sale_side?
  end

  def export_source_key
    voucher_sale_side? ? 'sale_id' : 'purchase_id'
  end

  def voucher_export_noun
    'voucher'
  end

  def voucher_export_title
    "Damage / Settlement — #{voucher_sale_side? ? 'Sales' : 'Purchase'}"
  end

  def record_label
    'Damage / settlement'
  end

  def redirect_after_save(verb)
    if params[:commit] == 'Save with Print'
      redirect_to v2_route("v2_#{@pos_setting_sys_type_downcase}_#{@object_name}_path", @model_object, pdf: true, print: true)
    else
      # Only Create returns to where #new was opened from; #edit never sets
      # :redirect_url, so on Update it is a stale one from an earlier #new.
      back = session.delete(:redirect_url) if verb == 'created'
      redirect_to back || v2_route("v2_#{@pos_setting_sys_type_downcase}_#{@table_name}_url"),
                  notice: "#{record_label} was successfully #{verb}."
    end
  end

  # The invoice a settlement can be made against: this side's own document.
  def source_invoice(id)
    return if id.blank?

    (voucher_sale_side? ? Sale : Purchase).find_by(id: id)
  end

  # A Damage made from +source+ opens as a return made from it does
  # (ReturnLimitLookup): each line with only what is left to take back -- on
  # the supplier side no more than is in stock -- and, for a product tracked
  # by serial number, the serials still to come back, none ticked.
  def settle_against(source)
    @model_object.sys_user_id = source.sys_user_id
    @model_object.public_send("#{voucher_sale_side? ? :sale : :purchase}_id=", source.id)
    left = returnable_left(source)
    serials = returnable_serials_of(source)
    units = serial_units_left(serials)
    source.line_items.each do |line|
      quantity = returnable_quantity(left, line)
      quantity &&= serial_capped_quantity(quantity, line, units)
      next unless quantity

      @model_object.settlement_items.build(
        product_id: line.product_id, item_id: line.item_id, quantity: quantity,
        sale_price: line.sale_price, cost_price: line.cost_price
      )
    end
    build_returnable_serials(serials)
    pick_return_lines
    nothing_left_to_return(source) if @model_object.settlement_items.empty?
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
    # The invoices a settlement can be made against, newest first (the one
    # already linked is kept even when it is older than the window).
    klass = voucher_sale_side? ? Sale : Purchase
    linked_id = @model_object&.public_send("#{voucher_sale_side? ? :sale : :purchase}_id")
    # Only invoices within the user's history (HistoryAccess).
    @source_invoices = klass.within_history.includes(:sys_user).order(id: :desc).limit(SOURCE_INVOICE_LIMIT).to_a
    @source_invoices.unshift(klass.find_by(id: linked_id)) if linked_id && @source_invoices.none? { |i| i.id == linked_id }
    @source_invoices.compact!
  end

  def set_index_filter_collections
    @products  = Product.all
    @items     = Item.all
    @accounts  = Account.all
    @customers = SysUser.where(user_group: %w[Customer Supplier Both Salesman Own])
    @staffs    = Staff.respond_to?(:loader_active_staff) ? Staff.loader_active_staff : Staff.all
    @users     = settlement_scope.distinct.pluck(:user_name).compact_blank.sort
  end

  def model_object_params
    voucher_params(params.require(@param_key).permit(*permitted_attributes))
  end

  def permitted_attributes
    [
      :sys_user_id, :kind, :total_bill, :amount, :discount_price, :status, :comment,
      :created_at, :account_id, :carriage, :loading, :order_id, :staff_id, :bill_no, :branch_id,
      :reference_no, :destination, :with_gst, :sale_id, :purchase_id,
      :external_comments, :deposit_type, :vat, :vat_prct,
      { purchase_sale_images: [],
        settlement_items_attributes: %i[id product_id item_id quantity cost_price sale_price
                                        total_cost_price total_sale_price discount_price extra_quantity
                                        extra_expence gst gst_amount purchase_sale_type comment expiry_date _destroy],
        expense_entries_attributes: %i[id expense_id amount comment status account_id expense_type_id expenseable_type expenseable_id _destroy],
        product_warranties_attributes: %i[id settlement_id product_id serial unit_details created_at _destroy],
        follow_ups_attributes: %i[id reminder_type task_type task_type_id priority created_by assigned_to_id date comment followable_id followable_type _destroy] }
    ]
  end

  def export_file
    export_data(@model_name)
  end
end
