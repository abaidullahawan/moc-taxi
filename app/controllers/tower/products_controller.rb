class Tower::ProductsController < ApplicationController
  include PdfCsvGeneralMethod
  before_action :check_access
  before_action :set_product, only: [:show, :edit, :update, :destroy]
  before_action :load_associated_product, only: [:new, :edit]
  skip_before_action :authenticate_user!, only: [:index]
  include CsvMethods
  # GET /products
  # GET /products.json
  def index
    @q = Product.includes(:product_category, :product_sub_category, :orders, :item_type,
                          purchase_sale_items: :purchase_sale_detail).ransack(params[:q])
    @status = ''
    @sold_units = @q.result.with_order_items.count
    @unsold_units = @q.result.without_order_items.count
    if params[:q].present?
      @status = params[:q][:size_6_in]
      params[:q][:size_6_in] = nil
      @code = params[:q][:code_cont_any]
      @item_type = params[:q][:item_type_title_cont_any]
      @product_category = params[:q][:product_category_title_cont_any]
      @product_sub_category = params[:q][:product_sub_category_title_cont_any]
      @q = Product.booked_plot.ransack(params[:q]) if @status == '0'
      @q = Product.open_plot.ransack(params[:q]) if @status == '1'
      @q = Product.secure_plot.ransack(params[:q]) if @status == '2'
      only_booked_plot = Product.only_booked_plot if @status == '3'
      @q = Product.where(id: only_booked_plot).ransack(params[:q]) if @status == '3'
      @q = Product.pending_plot.ransack(params[:q]) if @status == '4'
      @q = Product.canceled_plot.ransack(params[:q]) if @status == '5'

      params[:q][:size_6_in] = @status
    end
    @q.sorts = 'id desc' if @q.result.count.positive? && @q.sorts.empty?
    @product = Product.pluck(:id, :title, :code)
    @product_categories = ProductCategory.pluck(:id, :title, :code)
    @product_sub_categories = ProductSubCategory.pluck(:id, :title, :code)

    # @item_types = ItemType.all
    @item_types = ItemType.pluck(:id, :title, :code)
    p_ids = []
    if [params[:commission_in_per], params[:paid_in_per], params[:phone_number_in], params[:last_payment], params[:paid_in_per_less]].any?(&:present?)
      @q.result.each do |product|
        staff_deal_orders = product.orders
        next if staff_deal_orders.blank?

        token = staff_deal_orders.last&.purchase_sale_details&.first
        phone_no = staff_deal_orders.last&.sys_user&.contact&.phone_with_comma
        last_pay = staff_deal_orders.last&.sys_user&.ledger_books&.last&.created_at
        sys = staff_deal_orders.last&.sys_user&.ledger_books&.pluck('SUM(debit)', 'SUM(credit)')&.first
        sys_first = sys&.first.to_f
        sys_second = sys&.second.to_f
        paid_in_per = ((sys_second / sys_first) * 100).round(2).to_s
        commission_in_per = ((token&.carriage.to_f / sys_first) * 100).round(2).to_s
        next if params[:commission_in_per].present? && commission_in_per.to_f < params[:commission_in_per].to_f
        next if params[:paid_in_per].present? && paid_in_per.to_f <= params[:paid_in_per].to_f
        next if params[:paid_in_per_less].present? && paid_in_per.to_f >= params[:paid_in_per_less].to_f
        next if params[:phone_number_in].present? && phone_no.to_s.exclude?(params[:phone_number_in])
        next if params[:last_payment].present? && last_pay.present? && last_pay.to_date < params[:last_payment].to_date

        p_ids.push(product.id)
      end
      @q = @q.result.where(id: p_ids).ransack(params[:q])
    end
    if params.dig(:q, :size_6_in) == '1'
      product_ids = Product.on_order_lines(status: ['Clear', 'Order', 'UnClear', 'UnPrint', 'Printed', 'Pending']).pluck(:id)

      params[:q][:size_6_in] = nil
      @q = Product.where.not(id: product_ids).ransack(params[:q])
      @products = @q.result.page(params[:page]).per(100)
      export_file if params[:export_data].present?
      @products_total_price = @q.result.map { |result| result[:sale].to_f*(result[:marla].to_f + result[:square_feet].to_f / 225.0) }.sum
      @products_total_marla = @q.result.sum(:marla)
      @products_total_sq_ft = @q.result.sum(:square_feet)
      params[:q][:size_6_in] = 1
    else
      product = @q.result
      product = product.with_order_items if params.dig(:q, :sold_units).present?
      product = product.without_order_items if params.dig(:q, :unsold_units).present?
      @products = product.page(params[:page]).per(100)
      export_file if params[:export_data].present?
      @products_total_price = @q.result.map { |result| result[:sale].to_f*(result[:marla].to_f + result[:square_feet].to_f / 225.0) }.sum
      @products_total_marla = @q.result.sum(:marla)
      @products_total_sq_ft = @q.result.sum(:square_feet)
    end

    if params[:submit_pdf_staff_with].present? || params[:submit_pdf_staff].present?
      @q.sorts = 'item_type_title desc' if @q.result.count.positive? && @q.sorts.empty?
      @products = @q.result
      print_pdf('products', 'pdf.html', 'A4')
    end

    @pos_setting = PosSetting.first

    if params[:submit_pdf_staff_barcode].present?
      require 'barby'
      require 'barby/barcode/code_128'
      require 'barby/outputter/svg_outputter'
      @str = []
      @products.each do |product|
        code = product.code.to_s
        name = product.title.to_s
        @svg = Barby::Code128B.new(code).to_svg
        File.open("public/barcode#{code}.svg'", 'wb') { |f| f.write @svg }
        files_content = File.read("public/barcode#{code}.svg'")
        @str << [code, name, Base64.encode64(files_content).gsub("\n", '')]
      end
      @q.sorts = 'item_type_title desc' if @q.result.count.positive? && @q.sorts.empty?
      @products = @q.result
      print_pdf('index_bar', 'index_bar.pdf', 'A4')
    end

    product_charts

    return unless params[:csv_staff].present? || params[:csv_staff_with].present?
    @products = @q.result
    csv_data = products_csv
    request.format = 'csv'
    respond_to do |format|
      format.html
      format.csv { send_data csv_data, filename: "Unit/Inventory Detail - #{Date.today}.csv" }
    end
  end


  def show
    generate_barcode if params[:barcode].present?
    generate_qrcode
  end

  # GET /products/new
  def new
    @product = Product.new
  end

  # GET /products/1/edit
  def edit
  end

  # POST /products
  # POST /products.json
  def create
    @product = Product.new(product_params)
    calculate_stock if current_user.superAdmin.company_type == "batamega"

    respond_to do |format|
      if @product.save
        format.js
        format.html { redirect_to tower_products_path, notice: 'Product was successfully created.' }
        format.json { render :show, status: :created, location: @product }
      else
        load_associated_product
        format.html { render :new }
        format.json { render json: @product.errors, status: :unprocessable_entity }
      end
    end
  end

  # PATCH/PUT /products/1
  # PATCH/PUT /products/1.json
  def update
    respond_to do |format|
      if @product.update(product_params)
        calculate_stock if current_user.superAdmin.company_type == "batamega"
        format.html { redirect_to tower_products_path, notice: 'Product was successfully updated.' }
        format.json { render :show, status: :ok, location: @product }
      else
        load_associated_product
        format.html { render :edit }
        format.json { render json: @product.errors, status: :unprocessable_entity }
      end
    end
  end

  # DELETE /products/1
  # DELETE /products/1.json
  def destroy
    respond_to do |format|
      if destroy_product
        format.html { redirect_to tower_products_path, notice: 'Product was successfully destroyed.' }
        format.json { render :show, status: :ok, location: @product }
        format.js { render layout: false }
      else
        handle_deletion_error(format)
      end
    end
  end

  def get_product_data
    product_warranty_list = Product.pluck(:warranty_list).reject(&:blank?).join("\r\n")
    if params[:order_id].present?
      order = Order.find_by(id: params[:order_id])
      order_item = order.order_items.find_by_product_id(params[:product_id])
      if order_item.present?
        product = Product.find_by(id: params[:product_id])
        gst = (product.gst.present? && !product.gst.zero?) ? product.gst : product.vat
        respond_to do |format|
          format.json { render json: {status: 'success', cost: order_item.cost_price.to_f, sale: order_item.sale_price, stock: product.stock, serial: product.with_serial, warranty_list: product_warranty_list,size_1: product.size_1, size_2: product.size_2, size_3: product.size_3, size_4: product.size_4, size_5: product.size_5, size_6: product.size_6, size_7: product.size_7, size_8: product.size_8, size_9: product.size_9, size_10: product.size_10, size_11: product.size_11, size_12: product.size_12, size_13: product.size_13, gst: gst, sys_type: pos_setting_sys_type}, status: :ok}
        end
      else
        product = Product.find_by(id: params[:product_id])
        gst = (product.gst.present? && !product.gst.zero?) ? product.gst : product.vat
        respond_to do |format|
          format.json { render json: {status: 'success', cost: product.cost, sale: product.sale, stock: product.stock, serial: product.with_serial, warranty_list: product_warranty_list, size_1: product.size_1, size_2: product.size_2, size_3: product.size_3, size_4: product.size_4, size_5: product.size_5, size_6: product.size_6, size_7: product.size_7, size_8: product.size_8, size_9: product.size_9, size_10: product.size_10, size_11: product.size_11, size_12: product.size_12, size_13: product.size_13, gst: gst, sys_type: pos_setting_sys_type}, status: :ok}
        end
      end
    elsif params[:purchase_id].present?
      purchase = product_lookup_voucher(params[:purchase_id])
      purchase_item = purchase&.line_items&.find_by(product_id: params[:product_id])
      if purchase_item.present?
        product = Product.find_by(id: params[:product_id])
        gst = (product.gst.present? && !product.gst.zero?) ? product.gst : product.vat
        respond_to do |format|
          format.json { render json: {status: 'success', cost: purchase_item.cost_price.to_f, sale: purchase_item.sale_price, stock: product.stock, serial: product.with_serial, warranty_list: product_warranty_list,size_1: product.size_1, size_2: product.size_2, size_3: product.size_3, size_4: product.size_4, size_5: product.size_5, size_6: product.size_6, size_7: product.size_7, size_8: product.size_8, size_9: product.size_9, size_10: product.size_10, size_11: product.size_11, size_12: product.size_12, size_13: product.size_13, gst: gst, sys_type: pos_setting_sys_type}, status: :ok}
        end
      else
        product = Product.find_by(id: params[:product_id])
        gst = (product.gst.present? && !product.gst.zero?) ? product.gst : product.vat
        respond_to do |format|
          format.json { render json: {status: 'success', cost: product.cost, sale: product.sale, stock: product.stock, serial: product.with_serial, warranty_list: product_warranty_list, size_1: product.size_1, size_2: product.size_2, size_3: product.size_3, size_4: product.size_4, size_5: product.size_5, size_6: product.size_6, size_7: product.size_7, size_8: product.size_8, size_9: product.size_9, size_10: product.size_10, size_11: product.size_11, size_12: product.size_12, size_13: product.size_13, gst: gst, sys_type: pos_setting_sys_type}, status: :ok}
        end
      end
    else
      product = Product.find_by(id: params[:product_id])
      product_warranty_list = product.warranty_list if params[:transaction_type]=="sale"
      gst = (product.gst.present? && !product.gst.zero?) ? product.gst : product.vat
      respond_to do |format|
        format.json { render json: {status: 'success', cost: product.cost, sale: product.sale, stock: product.stock, serial: product.with_serial, warranty_list: product_warranty_list, size_1: product.size_1, size_2: product.size_2, size_3: product.size_3, size_4: product.size_4, size_5: product.size_5, size_6: product.size_6, size_7: product.size_7, size_8: product.size_8, size_9: product.size_9, size_10: product.size_10, size_11: product.size_11, size_12: product.size_12, size_13: product.size_13, gst: gst, marla: product.marla, square_feet: product.square_feet, sys_type: pos_setting_sys_type}, status: :ok}
      end
    end
  end

  def view_history
    @start_date = Date.today.beginning_of_month
    @end_date =  Date.today.end_of_month
    if params[:q].present?
      @start_date = params[:q][:created_at_gteq] if params[:q][:created_at_gteq].present?
      @end_date = params[:q][:created_at_lteq] if params[:q][:created_at_lteq].present?
      @item_id = params[:q][:item_id_eq] if params[:q][:item_id_eq].present?
      params[:q][:created_at_lteq] = params[:q][:created_at_lteq].to_date.end_of_day if params[:q][:created_at_lteq].present?
    end
    @event = %w[create update destroy]
    @q = PaperTrail::Version.where(item_type:"Product").order('created_at desc').ransack(params[:q])
    @product_logs = @q.result.page(params[:page])
    @product_sub_categories = ProductSubCategory.all.pluck(:id, :title).to_h
    @item_types = ItemType.all.pluck(:id, :title).to_h
    @product_categories = ProductCategory.all.pluck(:id, :title).to_h
    respond_to do |format|
      format.js
    end
  end

  def bulk_update_price
    product_ids = Product.on_order_lines(status: %w[Clear Order UnClear UnPrint Printed]).pluck(:id)
    @products = Product.where.not(id: product_ids)
                      .where(product_category_id: params[:bulk_update][:product_category_id],
                              product_sub_category_id: params[:bulk_update][:product_sub_category_id],
                              item_type_id: params[:bulk_update][:item_type_id])
    miniumum_sale = @products.minimum(:sale)
    if miniumum_sale.to_f < params[:bulk_update][:sale].to_f || current_user.super_admin?
      @products.update_all(sale: params[:bulk_update][:sale])
      flash[:notice] = 'Sale rates are updated successfully.'
    else
      flash[:alert] = "You can't set the price less than #{miniumum_sale}"
    end
    redirect_to tower_products_path
  end

  private

  # Use callbacks to share common setup or constraints between actions.
  def set_product
    @product = Product.find(params[:id])
  end

  def product_params
    params.require(:product).permit(
      :item_type_id,
      :code, :title,
      :product_category_id,
      :product_sub_category_id,
      :acquire_type,
      :purchase_type,
      :product_type,
      :purchase_unit,
      :purchase_factor,
      :cost,
      :sale,
      :minimum,
      :optimal,
      :maximum,
      :currency,
      :stock,
      :size_1,
      :size_2,
      :size_3,
      :size_4,
      :size_5,
      :size_6,
      :size_7,
      :size_8,
      :size_9,
      :size_10,
      :size_11,
      :size_12,
      :size_13,
      :raw_product_id,
      :gst, :vat,
      :hst,
      :pst,
      :qst,
      :with_serial,
      :warranty_list,
      :marla,
      :square_feet,
      :profile_image,
      :quantity_type,
      :weight_type,
      :persqrft,
      :links_attributes => [
        :id,
        :qrcode,
        :brcode,
        :herf,
        :title,
        :_destroy
      ]
    )
  end

  def product_charts
    @block_item = Product.joins(:item_type).group('item_types.title').sum(:sale)
    @block_keys = @block_item.keys.map { |a| a.gsub(' ', '-') }
    @block_count = @block_item.values

    @block_occurence = Product.joins(:item_type).group('item_types.title').count
    @b_title = @block_occurence.keys.map { |a| a.gsub(' ', '-') }
    @b_count = @block_occurence.values

    @category_revenue = Product.joins(:product_category).group('product_categories.title').sum(:sale)
    @cat_keys = @category_revenue.keys.map { |a| a.gsub(' ', '-') }
    @cat_sum = @category_revenue.values

    @sub_category_revenue = Product.joins(:product_sub_category).group('product_sub_categories.title').sum(:sale)
    @sub_cat_keys = @sub_category_revenue.keys.map { |a| a.gsub(' ', '-') }
    @sub_cat_sum = @sub_category_revenue.values

  end

  def export_file
    @data = Product.all
    headers = ['ID', 'Code', 'Unit Number', 'Item type', 'Category',
               'Sub Category', 'Cost', 'Square feet', 'Sale Price',
               'Downpayment', 'Monthly Installment', 'No of Installments',
               'Digging Amount', 'Grey Structure', '6 Baloon', 'Possession']
    file = CSV.generate(headers: true) do |csv|
      csv << headers
      @data.each do |d|
        csv << [d.id, d.code, d.title, d.item_type_id, d.product_category_id,
                d.product_sub_category_id, d.cost, d.square_feet,
                d.size_3, d.size_9, d.size_2, d.size_4, d.size_5, d.size_6, d.size_7, d.size_8]
      end
    end
    send_data file, type: 'text/csv; charset=utf-8; header=present', disposition: 'attachment; filename=products.csv'
  end

  def generate_barcode
    code = @product.code.to_s
    barcode_svg = generate_code128_barcode(code)
    save_and_encode_barcode(barcode_svg, 'barcode.svg')
    print_barcode('BarCode')
  end

  def generate_code128_barcode(code)
    require 'barby'
    require 'barby/barcode/code_128'
    require 'barby/outputter/svg_outputter'
    Barby::Code128B.new(code).to_svg
  end

  def save_and_encode_barcode(svg, filename)
    File.open("public/#{filename}", 'wb') { |f| f.write(svg) }
    svg_content = File.read("public/#{filename}")
    @str = Base64.encode64(svg_content).gsub("\n", '')
  end

  def generate_qrcode
    require 'rqrcode'
    qrcode = RQRCode::QRCode.new('http://lahoremodrencity.com/')
    @svg = generate_qrcode_svg(qrcode)
    save_and_encode_barcode(@svg, 'qrcode.svg')
  end

  def generate_qrcode_svg(qrcode)
    qrcode.as_svg(
      color: '000',
      shape_rendering: 'crispEdges',
      module_size: 11,
      standalone: true,
      use_path: true
    )
  end

  def load_associated_product
    @product_categories = ProductCategory.all
    @product_sub_categories = ProductSubCategory.all
    @raw_products = RawProduct.all
    @item_types = ItemType.all
  end

  def calculate_stock
    @product.stock = (1..13).sum { |i| @product.send("size_#{i}").to_i }
    @product.save!
  end

  def destroy_product
    @product.destroy
    true
  rescue ActiveRecord::InvalidForeignKey
    false
  end

  def handle_deletion_error(format)
    format.html { redirect_to products_path, alert: "Product can't be Deleted." }
    format.json { render :show, status: :ok, location: @product }
  end
end
