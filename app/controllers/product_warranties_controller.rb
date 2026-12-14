# One product's serials on one voucher. Each side's list and entry form is its
# own page -- Warranties In and Warranties Out (WarrantySerialsController) --
# and #index is the two together, Warranties In & Out, as this page was before
# the split. The old show/new/edit pages send to the side's form; create,
# update and destroy still answer JSON clients.
class ProductWarrantiesController < ApplicationController
  include WarrantySerialSearch

  before_action :set_product_warranty, only: [:show, :edit, :update, :destroy]
  before_action :check_access
  # Both sides are in serial_numbers, one row per serial, each with its side;
  # the In / Out pages read their mirror (warranties_in / warranties_out).
  before_action -> { @model = SerialNumber }, only: %i[index serials]

  # GET /product_warranties
  #
  # Warranties In & Out: the In / Out pages' filters plus an In / Out filter
  # (the way a serial moved, SerialNumber.movement_sql), then the two tabs --
  # Serial reconciliation (the In cards above the Out cards, then Remaining)
  # and Records (one row per serial, both ways in date order; a searched
  # serial's rows oldest first, default_record_sorts).
  # A status is a side's (SerialNumber::STATUSES): the same key means
  # different things for a bought and a sold serial, so the filter's value
  # carries the side ("purchase:in_stock").
  def index
    @tab = params[:tab] == 'records' ? 'records' : 'summary'
    set_serial_filters
    @status_side, @status = params[:status].to_s.split(':', 2)
    @status_side = @status = nil unless SerialNumber::STATUSES.fetch(@status_side.to_s, {}).key?(@status)
    @voucher_no = voucher_number
    @movement = params[:movement].presence_in(SerialNumber::MOVEMENTS)

    scope = filtered_scope
    scope = scope.where(voucher_keys_sql, n: @voucher_no.to_i) if @voucher_no
    scope = scope.where("(#{SerialNumber.movement_sql}) = ?", @movement) if @movement
    @q = scope.ransack(params[:q])
    @q.sorts = default_record_sorts if @q.sorts.empty?
    listed = @q.result
    if @status
      listed = listed.where(side: @status_side)
                     .where(Arel.sql("(#{SerialNumber.status_sql(@status_side)}) = #{SerialNumber.connection.quote(@status)}"))
    end
    records = listed.select("#{SerialNumber.quoted_table_name}.*, (#{SerialNumber.side_status_sql}) AS warranty_status")
                    .includes({ product: :item_type }, :sys_user, *voucher_associations)

    set_filter_choices

    respond_to do |format|
      format.html do
        @serials = records.page(params[:page])
        if @tab == 'summary'
          @reconciliation = warranty_cards(listed, movement_sql: "(#{SerialNumber.movement_sql})",
                                                   stock_sql: "(#{SerialNumber.status_sql('purchase')})")
        end
      end
      format.text { render plain: serial_lines(listed) }
      format.pdf do
        return redirect_back(fallback_location: product_warranties_path, alert: 'You cannot download this PDF.') unless check_can_download_pdf(@module_permission)
        return render_warranty_report(warranty_report, records, 'warranties_in_out') if warranty_report

        @serials = ExportRowLimit.load(records, :pdf)
        render pdf: 'warranties_in_out',
               template: 'product_warranties/index',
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
    redirect_back fallback_location: product_warranties_path, alert: e.message
  end

  # GET /product_warranties/1
  # GET /product_warranties/1.json
  def show
    respond_to do |format|
      format.html { redirect_to side_edit_path }
      format.json
    end
  end

  # GET /product_warranties/new
  # GET /product_warranties/new?side=sale
  def new
    redirect_to(params[:side] == 'sale' ? new_sale_warranty_path : new_purchase_warranty_path)
  end

  # GET /product_warranties/1/edit
  def edit
    redirect_to side_edit_path
  end

  # POST /product_warranties.json
  def create
    @product_warranty = ProductWarranty.new(product_warranty_params)

    respond_to do |format|
      if @product_warranty.save
        format.html { redirect_to side_list_path, notice: 'Product warranty was successfully created.' }
        format.json { render :show, status: :created, location: @product_warranty }
      else
        format.html { redirect_to new_product_warranty_path(side: (:sale if @product_warranty.sale_id.present?)), alert: @product_warranty.errors.full_messages.join(', ') }
        format.json { render json: @product_warranty.errors, status: :unprocessable_entity }
      end
    end
  end

  # PATCH/PUT /product_warranties/1.json
  def update
    respond_to do |format|
      if @product_warranty.update(product_warranty_params)
        format.html { redirect_to side_list_path, notice: 'Product warranty was successfully updated.' }
        format.json { render :show, status: :ok, location: @product_warranty }
      else
        format.html { redirect_to side_edit_path, alert: @product_warranty.errors.full_messages.join(', ') }
        format.json { render json: @product_warranty.errors, status: :unprocessable_entity }
      end
    end
  end

  # DELETE /product_warranties/1
  # DELETE /product_warranties/1.json
  def destroy
    list = side_list_path
    @product_warranty.destroy
    respond_to do |format|
      format.html { redirect_to list, notice: 'Product warranty was successfully destroyed.' }
      format.json { head :no_content }
    end
  end

  private
    # Use callbacks to share common setup or constraints between actions.
    def set_product_warranty
      @product_warranty = ProductWarranty.find(params[:id])
    end

    # Serials that went out (a sale, a purchase return) are on Warranties Out.
    def sale_side?
      @product_warranty&.sale_id.present? || @product_warranty&.purchase_return_id.present?
    end

    def side_list_path
      sale_side? ? sale_warranties_path : purchase_warranties_path
    end

    def side_edit_path
      sale_side? ? edit_sale_warranty_path(@product_warranty) : edit_purchase_warranty_path(@product_warranty)
    end

    # Only allow a list of trusted parameters through.
    def product_warranty_params
      params.require(:product_warranty).permit(:purchase_id, :sale_id, :product_id, :serial)
    end
end
