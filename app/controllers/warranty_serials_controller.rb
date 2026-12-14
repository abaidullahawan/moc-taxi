# frozen_string_literal: true

# Warranties In (/purchase_warranties) and Warranties Out (/sale_warranties):
# one row per serial, a table per way it moved (WarrantyIn: purchases, sale
# returns, customer damage; WarrantyOut: sales, purchase returns, supplier
# damage -- kept by WarrantySerials), each on its own page. The subclasses only
# name the page ('purchase' = In, 'sale' = Out); both answer to the Product
# warranties permission (ApplicationController#check_access).
#
# Each page keeps the old product_warranties layout: the filters, then two
# tabs -- Serial reconciliation (a collapsible card per kind of voucher, with
# its count and serials, and Remaining on In) and Records (one row per
# serial). The filters apply to both.
#
# Every filter is a query on the side's table, so a serial is found by an
# indexed lookup rather than a LIKE over the product_warranties text boxes, and
# the status (in stock / sold / returned / damaged) is the model's status_sql --
# one definition for the column, its filter and the reconciliation.
class WarrantySerialsController < ApplicationController
  include WarrantySerialSearch

  before_action :check_access
  before_action :set_side
  before_action :set_warranty, only: %i[edit update destroy]

  # Vouchers the form's picker offers: the newest of the side, and the one the
  # row is on.
  VOUCHER_CHOICES = 500

  # The voucher keys each page's form can enter serials against -- In: a
  # purchase or a sale return, Out: a sale or a purchase return. A new row
  # goes on the first, an existing one keeps its own.
  FORM_KEYS = { 'purchase' => %w[purchase_id sale_return_id], 'sale' => %w[sale_id purchase_return_id] }.freeze

  def index
    @tab = params[:tab] == 'records' ? 'records' : 'summary'
    @statuses = @model.statuses
    set_serial_filters
    @status = params[:status].presence_in(@statuses.keys)
    @voucher_no = voucher_number

    scope = filtered_scope
    scope = scope.where(voucher_keys_sql, n: @voucher_no.to_i) if @voucher_no
    @q = scope.ransack(params[:q])
    @q.sorts = default_record_sorts if @q.sorts.empty?
    listed = @q.result
    listed = listed.where(Arel.sql("(#{@model.status_sql}) = #{@model.connection.quote(@status)}")) if @status
    records = listed.select("#{@model.quoted_table_name}.*, (#{@model.status_sql}) AS warranty_status")
                    .includes({ product: :item_type }, :sys_user, *voucher_associations)

    set_filter_choices

    respond_to do |format|
      format.html do
        # The Records tab carries its count on the summary tab too.
        @serials = records.page(params[:page])
        if @tab == 'summary'
          @reconciliation = warranty_cards(listed, movement_sql: @model.connection.quote(@model.movement),
                                                   stock_sql: (@model == WarrantyIn ? @model.status_sql : 'NULL'))
        end
      end
      format.text { render plain: serial_lines(listed) }
      format.pdf do
        return redirect_back(fallback_location: url_for(action: :index), alert: 'You cannot download this PDF.') unless check_can_download_pdf(@module_permission)
        return render_warranty_report(warranty_report, records, "#{@side}_warranties") if warranty_report

        @serials = ExportRowLimit.load(records, :pdf)
        render pdf: "#{@side}_warranties",
               template: 'warranty_serials/index',
               formats: [:pdf],
               layout: 'pdf.html',
               page_size: 'A4',
               orientation: 'Landscape',
               margin: { top: 6, bottom: 10, left: 6, right: 6 },
               encoding: 'UTF-8',
               footer: { right: '[page] of [topage]' },
               show_as_html: params[:debug].present?
      end
    end
  rescue ExportRowLimit::Exceeded => e
    redirect_back fallback_location: url_for(action: :index), alert: e.message
  end

  # One product's serials on one voucher: a product_warranties row, the box
  # the voucher form has per product. Saving it rewrites that row's serial
  # rows (WarrantySerials).
  def new
    @warranty = ProductWarranty.new(product_id: params[:product_id])
    @warranty[FORM_KEYS.fetch(@side).first] = params[:voucher_id] if params[:voucher_id].present?
    render_form
  end

  def create
    @warranty = ProductWarranty.new(warranty_params)
    @warranty.check_serials = true
    if @warranty.save
      redirect_to saved_list_path, notice: "#{serial_count_label} saved."
    else
      render_form(:unprocessable_entity)
    end
  end

  def edit
    render_form
  end

  def update
    @warranty.assign_attributes(warranty_params)
    @warranty.check_serials = true
    if @warranty.save
      redirect_to saved_list_path, notice: "#{serial_count_label} saved."
    else
      render_form(:unprocessable_entity)
    end
  end

  def destroy
    list = saved_list_path
    if (refusal = @warranty.removal_refusal)
      return redirect_to list, alert: "Not removed — #{refusal}. Change the serials instead."
    end

    @warranty.destroy
    redirect_to list, notice: 'The serials were removed from that voucher.'
  end

  private

  def side
    raise NotImplementedError
  end

  def set_side
    @side = side
    @model = WarrantySerial.model_for(@side)
  end

  # A row of the other side is sent to that side's page; a stock-take's row is
  # changed only by undoing that stock-take.
  def set_warranty
    @warranty = ProductWarranty.find(params[:id])
    # The serials of a document older than the user may see are refused (HistoryAccess).
    voucher = @warranty.respond_to?(:voucher) ? @warranty.voucher : nil
    return refuse_history_access if voucher && !history_visible?(voucher)
    if @warranty.has_attribute?(:serial_adjustment_id) && @warranty.serial_adjustment_id.present?
      return redirect_to(serial_adjustment_path(@warranty.serial_adjustment_id),
                         alert: 'These serials were saved by a stock-take. Undo the stock-take to change them.')
    end

    other = (FORM_KEYS.keys - [@side]).first
    return unless FORM_KEYS.fetch(other).include?(@warranty.voucher_key)

    redirect_to(other == 'sale' ? edit_sale_warranty_path(@warranty) : edit_purchase_warranty_path(@warranty))
  end

  def render_form(status = :ok)
    @voucher_field = @warranty.voucher_key.presence_in(FORM_KEYS.fetch(@side)) || FORM_KEYS.fetch(@side).first
    model = VoucherLinked::VOUCHER_KEYS.fetch(@voucher_field).to_s.camelize.constantize
    recent = model.includes(:sys_user).order(created_at: :desc, id: :desc).limit(VOUCHER_CHOICES).to_a
    current = @warranty[@voucher_field]
    recent.unshift(model.find_by(id: current)) if current.present? && recent.none? { |v| v.id == current.to_i }
    @vouchers = recent.compact
    @products = Product.order(:title)
    render :form, status: status
  end

  def warranty_params
    params.require(:product_warranty).permit(:product_id, :serial, *FORM_KEYS.fetch(@side))
  end

  # The list of the side, on Records, showing the voucher the serials were
  # saved on.
  def saved_list_path
    key = @warranty.voucher_key
    query = { tab: 'records', from: '', to: '' }
    query[:q] = { "#{key}_eq" => @warranty[key] } if key
    @side == 'sale' ? sale_warranties_path(query) : purchase_warranties_path(query)
  end

  def serial_count_label
    n = WarrantySerials.serial_lines(@warranty.serial).size
    "#{n} #{'serial'.pluralize(n)}"
  end
end
