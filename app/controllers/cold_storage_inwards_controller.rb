# frozen_string_literal: true

# FollowUps Controller
class ColdStorageInwardsController < ApplicationController
  # Retired: cold-storage inwards are kept by the cold-storage module
  # (see RetiredLegacyScreen). Its reports open their v2 successors.
  include RetiredLegacyScreen

  RETIRED_REPORTS = {
    'stock_report_in_out' => 'stock_report', 'seasonal_stock_report' => 'stock_report',
    'stock_report_by_arti' => 'stock_by_party', 'bill_report_for_arti' => 'arti_bill_list',
    'detail_bill_report_for_arti' => 'arti_bill_list', 'list_for_arti_bill' => 'arti_bill_list',
    'list_for_arti_bill_report' => 'arti_bill_list'
  }.freeze

  private def retired_screen_path
    report = RETIRED_REPORTS[action_name]
    v2_route(report ? "#{report}_v2_#{@pos_setting_sys_type_downcase}_cold_storage_inwards_path" : "v2_#{@pos_setting_sys_type_downcase}_cold_storage_inwards_path")
  rescue NoMethodError
    nil
  end

  include PdfCsvGeneralMethod
  include InwardsHelper

  before_action :set_cold_storage, only: %i[show edit update destroy bill_report_for_arti detail_bill_report_for_arti]
  before_action :index_edit_new_data, only: %i[new show edit index]

  def index
    date_search
    index_data
    @q = PurchaseSaleDetail.includes(:order, :account, :sys_user,
                                     purchase_sale_items: :product).ransack(params[:q])
    purchase_sale_detail = @q.result.distinct.where(transaction_type: 'InWard')
    @purchase_sale_details = purchase_sale_detail.order('purchase_sale_details.created_at desc').page(params[:page]).per(100)
    @pdf_orders = @q.result.distinct.where(transaction_type: 'InWard')
    @cold_storage_inward_total = PurchaseSaleDetail.joins(:purchase_sale_items).where(transaction_type: 'InWard').group('purchase_sale_details.id').sum('purchase_sale_items.size_9')
    if params[:pdf].present?
      download_cold_storage_inwards_pdf_file
    end
  end

  def new
    @purchase_sale_details = PurchaseSaleDetail.all
    @purchase_sale_detail = PurchaseSaleDetail.new(order_id: params[:order_id],
                                                   sys_user_id: params[:sys_user_id])
    if params[:order_id].present?
      order=Order.find(params[:order_id])
      order.order_items.each do |ord|
        @purchase_sale_detail.purchase_sale_items.build(product_id: ord.product_id, size_13: ord.marka, size_12: ord.builty_no, size_11: ord.vehicle_no, size_10: ord.challan_no, size_9: ord.quantity, quantity: ord.quantity)
      end
    end
    @staffs = Staff.joins(:department).where('departments.active': true)
  end

  def edit
    @staffs = Staff.joins(:department).where('departments.active': true)
  end

  def create
    PurchaseSaleDetail.maximum(:id).present? ? psd = PurchaseSaleDetail.maximum(:id).next : psd=1
    create_data
    balance = @sysuser.balance
    fullbalance = balance.to_f - purchase_sale_detail_params[:amount].to_f
    respond_to do |format|
      if @purchase_sale_detail.save!
        @ledger_book = LedgerBook.new(sys_user_id: @sysuser.id, debit: purchase_sale_detail_params[:amount].to_f,
          credit: 0.0, balance: fullbalance, comment: "Voucher #" + psd.to_s+"  ||  " +
          (purchase_sale_detail_params["created_at(3i)"])+"/" +(purchase_sale_detail_params["created_at(2i)"])+"/"+
          (purchase_sale_detail_params["created_at(1i)"])+" "+ @time.strftime("at %I:%M%p"),
          purchase_sale_detail_id: @purchase_sale_detail.id,account_id: @purchase_sale_detail.account_id)
        @ledger_book.save!
        if @purchase_sale_detail.staff_id.present?
          # @purchase_sale_detail.salary_detail_id=salary_detail.id
          staff = @purchase_sale_detail.staff
          staff.wage_debit += @purchase_sale_detail.carriage+@purchase_sale_detail.loading
          staff.balance += @purchase_sale_detail.carriage+@purchase_sale_detail.loading
          staff.save!
          @purchase_sale_detail.salary_details.create(staff_id: @purchase_sale_detail.staff_id, amount: @purchase_sale_detail.carriage, comment: "Carriage", total_balance: staff.balance-@purchase_sale_detail.loading,quantity: @purchase_sale_detail.purchase_sale_items_quantities, created_at: @purchase_sale_detail.created_at)
          @purchase_sale_detail.salary_details.create(staff_id: @purchase_sale_detail.staff_id, amount: @purchase_sale_detail.loading, comment: "Loading", total_balance: staff.balance,created_at: @purchase_sale_detail.created_at)
          # @purchase_sale_detail.save!
        end
        format.html { redirect_to order_inwards_path, notice: 'Cold Storage was successfully created.' }
        format.json { render :show, status: :created, location: @purchase_sale_detail }
      else
        format.html { render :new }
        format.json { render json: @purchase_sale_detail.errors, status: :unprocessable_entity }
      end
    end
  end

  def show
    download_inward_show_pdf_file if params[:pdf].present?
  end

  def update
    @pos_setting = PosSetting.first
    respond_to do |format|
      purchase = Hash.new
      @purchase_sale_detail.purchase_sale_items.each do |item|
        purchase[item.product_id]=item.quantity if item.product_id.present?
      end
      before_update_carriage_loading = @purchase_sale_detail.carriage+@purchase_sale_detail.loading
      @before_products_cost = @purchase_sale_detail.purchase_sale_items.group(:product_id).sum(:cost_price)
      @before_products_quantity = @purchase_sale_detail.purchase_sale_items.group(:product_id).sum('purchase_sale_items.quantity')
      @before_products_count = @purchase_sale_detail.purchase_sale_items.group(:product_id).count
      if @purchase_sale_detail.update!(purchase_sale_detail_params)
        products = @purchase_sale_detail.purchase_sale_items.pluck(:product_id, 'purchase_sale_items.quantity', :cost_price)
        products.each do |product|
          if purchase[product.first].present?
            product_quantity = product.second.to_f-purchase[product.first].to_f
            productstock = Product.find(product.first)
            cost_price =(((productstock.cost.to_f)*(([productstock.stock.to_f, 0].max).to_f))-((@before_products_cost[product.first].to_f/@before_products_count[product.first].to_f)*@before_products_quantity[product.first].to_f)+(product.last.to_f*product.second.to_f))/([productstock.stock.to_f, 0].max.to_f+product.second.to_f-@before_products_quantity[product.first].to_f)
            if cost_price.present? && !cost_price.nan?
              productstock.update!(stock: productstock.stock.to_f+ product_quantity,cost: cost_price.to_f)
            else
              productstock.update!(stock: productstock.stock.to_f + product_quantity)
            end
          end
        end
        if @purchase_sale_detail.salary_details.present?
          if @purchase_sale_detail.staff.present?
            staff=@purchase_sale_detail.staff
            staff.wage_debit = ((@purchase_sale_detail.carriage+@purchase_sale_detail.loading)-before_update_carriage_loading+staff.wage_debit)
            staff.balance = ((@purchase_sale_detail.carriage+@purchase_sale_detail.loading)-before_update_carriage_loading+staff.balance)
            staff.save!
            @purchase_sale_detail.salary_details.first.update(staff_id: @purchase_sale_detail.staff_id, amount: @purchase_sale_detail.carriage, comment: "Carriage" , total_balance: staff.balance-@purchase_sale_detail.loading,quantity: @purchase_sale_detail.purchase_sale_items_quantities, created_at: @purchase_sale_detail.created_at)
            @purchase_sale_detail.salary_details.last.update(staff_id: @purchase_sale_detail.staff_id, amount: @purchase_sale_detail.loading, comment: "Loading", total_balance: staff.balance,created_at: @purchase_sale_detail.created_at)
          end
        else
          # @purchase_sale_detail.salary_detail_id=salary_detail.id
          if @purchase_sale_detail.staff.present?
            staff=@purchase_sale_detail.staff
            staff.wage_debit = ((@purchase_sale_detail.carriage+@purchase_sale_detail.loading)-before_update_carriage_loading+staff.wage_debit)
            staff.balance = ((@purchase_sale_detail.carriage+@purchase_sale_detail.loading)-before_update_carriage_loading+staff.balance)
            staff.save!
            @purchase_sale_detail.salary_details.build(staff_id: @purchase_sale_detail.staff_id, amount: @purchase_sale_detail.carriage, comment: "Carriage", total_balance: staff.balance-@purchase_sale_detail.loading,quantity: @purchase_sale_detail.purchase_sale_items_quantities, created_at: @purchase_sale_detail.created_at)
            @purchase_sale_detail.salary_details.build(staff_id: @purchase_sale_detail.staff_id, amount: @purchase_sale_detail.loading, comment: "Loading", total_balance: staff.balance,created_at: @purchase_sale_detail.created_at)
          end
        end
        @purchase_sale_detail.save!
        UserLedgerBookJob.perform_later(current_user.superAdmin.company_type, @purchase_sale_detail.sys_user_id)
        AccountPaymentJob.perform_later(current_user.superAdmin.company_type, @purchase_sale_detail.account_id)
        SalaryDetailJob.perform_later(current_user.superAdmin.company_type, @purchase_sale_detail.staff_id)
        format.html { redirect_to cold_storage_inwards_path, notice: 'Inward was successfully updated.' }
        format.json { render :show, status: :ok, location: @purchase_sale_detail }
      else
        format.html { render :edit }
        format.json { render json: @purchase_sale_detail.errors, status: :unprocessable_entity }
      end
    end
  end

  def destroy
    type = @purchase_sale_detail.transaction_type
    @products = Product.where(id:@purchase_sale_detail.purchase_sale_items.pluck(:product_id))
    @purchase_sale_detail.destroy
    ledger_book = @purchase_sale_detail.sys_user.ledger_books.last
    UserLedgerBookJob.perform_later(current_user.superAdmin.company_type,@purchase_sale_detail.sys_user_id)
    AccountPaymentJob.perform_later(current_user.superAdmin.company_type,@purchase_sale_detail.account_id)
    SalaryDetailJob.perform_later(current_user.superAdmin.company_type,@purchase_sale_detail.staff_id)
    respond_to do |format|
      format.html { redirect_to cold_storage_outwards_path, notice: 'Purchase sale detail was successfully destroyed.' }
      format.json { head :no_content }
      format.js   { render :layout => false }
    end
  end

  def stock_report_in_out
    @pdf_rep = PurchaseSaleDetail.includes(:sys_user, purchase_sale_items: :product)
    in_report = @pdf_rep.where(transaction_type: 'InWard').group('sys_users.name').sum('purchase_sale_items.size_9')
    out_report = @pdf_rep.where(transaction_type: 'OutWard').group('sys_users.name').sum('purchase_sale_items.size_9')
    @pdf_inward_total = @pdf_rep.where(transaction_type: 'InWard').sum('purchase_sale_items.size_9')
    @pdf_outward_total = @pdf_rep.where(transaction_type: 'OutWard').sum('purchase_sale_items.size_9')
    @merged_hash =  in_report.merge(out_report) { |key, old_val, new_val| [old_val, new_val] }
    in_prod_rooms = @pdf_rep.where('transaction_type': 'InWard').group("products.title","purchase_sale_items.size_8").having("purchase_sale_items.size_8 BETWEEN 1 AND 5").sum('purchase_sale_items.size_9')
    out_prod_rooms = @pdf_rep.where('transaction_type': 'OutWard').group("products.title","purchase_sale_items.size_8").having("purchase_sale_items.size_8 BETWEEN 1 AND 5").sum('purchase_sale_items.size_9')
    @merged_hash_rem = in_prod_rooms.merge(out_prod_rooms) { |key, a_val, b_val| a_val.to_f - b_val.to_f }
    get_room_product_rem_total
    generate_pdf('' ,'Stock-Report', 'pdf.html', 'A4', false, 'cold_storage_inwards/stock_report_in_out.pdf.erb')

  end

  def seasonal_stock_report
    @products = Product.all
    if params[:q].present?
      @created_at_gteq = params[:q][:created_at_gteq] if params[:q][:created_at_gteq].present?
      @created_at_lteq = params[:q][:created_at_lteq] if params[:q][:created_at_lteq].present?
      params[:q][:created_at_lteq] = params[:q][:created_at_lteq].to_date.end_of_day if params[:q][:created_at_lteq].present?
    end
    @q = PurchaseSaleDetail.joins(:sys_user, purchase_sale_items: :product).ransack(params[:q])
    in_prod_rooms = @q.result.where('transaction_type': 'InWard').group("products.title","purchase_sale_items.size_8").having("purchase_sale_items.size_8 BETWEEN 1 AND 5").sum('purchase_sale_items.size_9')
    out_prod_rooms = @q.result.where('transaction_type': 'OutWard').group("products.title","purchase_sale_items.size_8").having("purchase_sale_items.size_8 BETWEEN 1 AND 5").sum('purchase_sale_items.size_9')
    @merged_hash_rem = in_prod_rooms.merge(out_prod_rooms) { |key, a_val, b_val| a_val.to_f - b_val.to_f }
    @total_stock = @merged_hash_rem.values.map(&:to_f).sum
    in_prod_parties = @q.result.where('transaction_type': 'InWard').group("sys_users.name").sum('purchase_sale_items.size_9')
    out_prod_parties = @q.result.where('transaction_type': 'OutWard').group("sys_users.name").sum('purchase_sale_items.size_9')
    @pdf_inward_total = @q.result.where('transaction_type': 'InWard').sum('purchase_sale_items.size_9')
    @pdf_outward_total = @q.result.where('transaction_type': 'OutWard').sum('purchase_sale_items.size_9')
    @merged_hash_party_rem = in_prod_parties.merge(out_prod_parties) { |key, old_val, new_val| [old_val, new_val] }
    get_seasonal_room_product_rem_total
    if params[:submit_pdf].present?
      generate_pdf('' ,'Seasonal-Stock-Report', 'pdf.html', 'A4', false, 'cold_storage_inwards/seasonal_stock_report.pdf.erb')
    end
  end

  def bill_report_for_arti
    @start_date = (Date.today-731).beginning_of_day
    @end_date = Date.today.end_of_day

    @inward_items = PurchaseSaleItem.joins(:purchase_sale_detail).where('purchase_sale_details.id':@purchase_sale_detail.id,'purchase_sale_details.transaction_type':"InWard",'purchase_sale_details.created_at': @start_date..@end_date).order('purchase_sale_details.created_at ASC')
    
    @outward_items = Array.new
    @inward_items.each do |inward_item|
      @outward_items << PurchaseSaleItem.joins(:purchase_sale_detail).where('purchase_sale_details.sys_user_id':@purchase_sale_detail.sys_user_id).where('purchase_sale_details.transaction_type':["OutWard"]).where(size_13: inward_item.size_13,size_10: inward_item.size_10,product_id: inward_item.product_id,'purchase_sale_details.created_at': @start_date..@end_date).pluck(:id)
    end
    @outward_items_data = PurchaseSaleItem.where(id: @outward_items.flatten).order(closed_date: :asc).group(:closed_date).sum(:size_9)
    @outward_items_data_list = PurchaseSaleItem.where(id: @outward_items.flatten)
    sorted_inward_bill_data
    generate_pdf(@sorted_data.as_json, 'Inward', 'pdf.html', 'A4', false, 'cold_storage_inwards/aarti_bill.pdf.erb')
  end

  def detail_bill_report_for_arti
    sorted_inward_bill_data
    generate_pdf(@sorted_data.as_json, 'Inward', 'pdf.html', 'A4', false, 'cold_storage_inwards/detailed_aarti_bill.pdf.erb')
  end

  def list_for_arti_bill
    date_search
    @suppliers = SysUser.all
    @q = PurchaseSaleDetail.includes(purchase_sale_items: [product: :item_type]).where(transaction_type: "InWard").ransack(params[:q])
    aarti_bill_list_data
    if params[:submit_pdf].present?
      generate_pdf(@sorted_data.as_json, 'Inward', 'pdf.html', 'A4', false, 'cold_storage_inwards/list_aarti_bill.pdf.erb')
    end
  end

  def stock_report_by_arti
    date_search
    @suppliers = SysUser.all
    @products = Product.all
    
    @q = PurchaseSaleItem.joins(:purchase_sale_detail).includes(:purchase_sale_detail,product: :item_type).where('purchase_sale_details.transaction_type': "InWard").ransack(params[:q])
    @p = PurchaseSaleItem.joins(:purchase_sale_detail).includes(:purchase_sale_detail,product: :item_type).where('purchase_sale_details.transaction_type': "OutWard").ransack(params[:q])
    
    @inward_products = @q.result.group('products.title').sum(:quantity)
    @outward_products = @p.result.group('products.title').sum(:quantity)
    
    @inward_products_total = @q.result.sum(:quantity)
    @outward_products_total = @p.result.sum(:quantity)
    
    if params[:submit_pdf].present?
      generate_pdf(@sorted_data.as_json, 'Inward', 'pdf.html', 'A4', false, 'cold_storage_inwards/stock_report_by_arti.pdf.erb')
    end
  end

  def list_for_arti_bill_report
    date_search
    @suppliers = SysUser.all
    @q = PurchaseSaleDetail.includes(purchase_sale_items: [product: :item_type]).where(transaction_type: "InWard").ransack(params[:q])
    aarti_bill_list_data_report
    if params[:submit_pdf].present?
      generate_pdf(@sorted_data.as_json, 'Inward', 'pdf.html', 'A4', false, 'cold_storage_inwards/list_aarti_bill.pdf.erb')
    end
  end
  private

  def set_cold_storage
    @purchase_sale_detail = PurchaseSaleDetail.find(params[:id])
  end

  def index_edit_new_data
    @orders = Order.all
    @customers = SysUser.where(:user_group=>['Customer','Both','Salesman'])
    @suppliers = SysUser.all
    @accounts = Account.all
    @products = Product.all
  end

  def index_data
    @users = PurchaseSaleDetail.pluck(:user_name).uniq
    @items = Item.all
    @staffs = Staff.loader_active_staff
    @total_stock = PurchaseSaleDetail.joins(:purchase_sale_items).includes(:purchase_sale_items).where(
      transaction_type: 'InWard').pluck('purchase_sale_items.size_9').compact&.map(&:to_f).sum
  end

  def date_search
    @created_at_gteq = DateTime.current.beginning_of_month
    @created_at_lteq = DateTime.now
    if params[:q].present?
      @created_at_gteq = params[:q][:created_at_gteq] if params[:q][:created_at_gteq].present?
      @created_at_lteq = params[:q][:created_at_lteq] if params[:q][:created_at_lteq].present?
      params[:q][:created_at_lteq] = params[:q][:created_at_lteq].to_date.end_of_day if params[:q][:created_at_lteq].present?
    end
  end

  def create_data
    @sysuser = SysUser.find_by_id(purchase_sale_detail_params[:sys_user_id]).present? ? SysUser.find_by_id(purchase_sale_detail_params[:sys_user_id]) : SysUser.first
    @time = Time.zone.now
    @purchase_sale_detail = PurchaseSaleDetail.new(purchase_sale_detail_params)
    @id = PurchaseSaleDetail.where(created_at: Time.zone.now.beginning_of_day..Time.zone.now.end_of_day)
    @purchase_sale_detail.voucher_id = @id
    @purchase_sale_detail.user_name = current_user.name
  end

  def download_cold_storage_inwards_pdf_file
    @item_types = ItemType.all
    @item_wise = Hash.new
    @pdf_orders_total = Hash.new
    @pdf_inward_total = Hash.new
    @pdf_prod_total = Hash.new
    @pdf_marka_total = Hash.new
    @pdf_prod_mazdoori_total = Hash.new
    @pdf_prod_order_total = Hash.new
    @item_types.each do |item|
      @item_wise[item.title] = PurchaseSaleDetail.includes(:order, :account, :sys_user,purchase_sale_items: [product: :item_type]).where('products.item_type_id':item).ransack(params[:q]).result.distinct.where(transaction_type: 'InWard')
      pdf_purchase_sale = PurchaseSaleDetail.joins(:sys_user, purchase_sale_items: [product: :item_type]).where('products.item_type_id':item).ransack(params[:q]).result.where(transaction_type: 'InWard')
      @pdf_orders_total[item.title] =  pdf_purchase_sale.pluck('purchase_sale_items.size_9').compact&.map(&:to_f).sum
      @pdf_inward_total[item.title] =  pdf_purchase_sale.group('sys_users.name').sum('purchase_sale_items.size_9')
      @pdf_prod_total[item.title]  =  pdf_purchase_sale.group('products.title').sum('purchase_sale_items.size_9')
      @pdf_prod_order_total[item.title]  =  pdf_purchase_sale.group('products.title').count 
      @pdf_prod_mazdoori_total[item.title]  =  pdf_purchase_sale.group('products.title').sum('purchase_sale_items.thakadar_mazdoori') 
      @pdf_marka_total[item.title] = pdf_purchase_sale.group('purchase_sale_items.size_13').sum('purchase_sale_items.size_9')
    end
    
    @sys_users = @q.result
    sorted_inward_data
    generate_pdf(@sorted_data_wise.as_json, 'Inward', 'pdf.html', 'A4', false, 'cold_storage_inwards/index.pdf.erb')
  end

  def download_inward_show_pdf_file
    sorted_inward_show_data
    generate_pdf(@sorted_data.as_json, 'Inward', 'pdf.html', 'A4', false, 'cold_storage_inwards/show.pdf.erb')
  end

  def get_seasonal_room_product_rem_total
    room_in_qty = @q.result.where('transaction_type': 'InWard').group("purchase_sale_items.size_8").sum('purchase_sale_items.size_9')
    room_out_qty = @q.result.where('transaction_type': 'OutWard').group("purchase_sale_items.size_8").sum('purchase_sale_items.size_9')
    @merged_room_rem_total = room_in_qty.merge(room_out_qty) { |key, a_val, b_val| a_val.to_f - b_val.to_f }
    prod_in_qty = @q.result.where('transaction_type': 'InWard').group("products.title").sum('purchase_sale_items.size_9')
    prod_out_qty = @q.result.where('transaction_type': 'OutWard').group("products.title").sum('purchase_sale_items.size_9')
    @merged_prod_rem_total = prod_in_qty.merge(prod_out_qty) { |key, a_val, b_val| a_val.to_f - b_val.to_f }
  end

  def get_room_product_rem_total
    room_in_qty = @pdf_rep.where('transaction_type': 'InWard').group("purchase_sale_items.size_8").sum('purchase_sale_items.size_9')
    room_out_qty =  @pdf_rep.where('transaction_type': 'OutWard').group("purchase_sale_items.size_8").sum('purchase_sale_items.size_9')
    @merged_room_rem = room_in_qty.merge(room_out_qty) { |key, a_val, b_val| a_val.to_f - b_val.to_f }
    prod_in_qty =  @pdf_rep.where('transaction_type': 'InWard').group("products.title").sum('purchase_sale_items.size_9')
    prod_out_qty =  @pdf_rep.where('transaction_type': 'OutWard').group("products.title").sum('purchase_sale_items.size_9')
    @merged_prod_rem = prod_in_qty.merge(prod_out_qty) { |key, a_val, b_val| a_val.to_f - b_val.to_f }
  end

  def purchase_sale_detail_params
    params.require(:purchase_sale_detail).permit(
      :sys_user_id,
      :transaction_type,
      :total_bill,
      :amount,
      :discount_price,
      :status, :comment,
      :voucher_id,
      :created_at,
      :account_id,
      :carriage,
      :loading,
      :order_id,
      :created_at,
      :staff_id,
      :bill_no,
      :user_name,
      :destination,
      :l_c,
      :g_d,
      :g_d_type,
      :g_d_date,
      :quantity,
      :dispatched_to,
      :despatch_date,
      :job_no,
      :reference_no,
      :company_name,
      :party_rent,
      :with_gst,
      purchase_sale_images: [],
      :purchase_sale_items_attributes => [
        :id,
        :purchase_sale_detail_id,
        :item_id,
        :product_id,
        :quantity,
        :cost_price,
        :sale_price,
        :status,
        :comment,
        :total_cost_price,
        :total_sale_price,
        :transaction_type,
        :size_1,:size_2,:size_3,:size_4,:size_5,:size_6,:size_7,:size_8,:size_9,:size_10,:size_11,:size_12,:size_13,
        :inward_date,
        :closed_date,
        :rent_pandri,
        :panelty_pandri,
        :total_pandri_bill,
        :discount_price,
        :purchase_sale_type,
        :created_at,
        :expiry_date,
        :extra_expence,
        :extra_quantity,
        :gst,
        :gst_amount,
        :thakadar_mazdoori,
        :_destroy
      ],
      :expense_entries_attributes => [
        :id,
        :expense_id,
        :amount,
        :comment,
        :status,
        :account_id,
        :expense_type_id,
        :expenseable_type,
        :expenseable_id,
        :_destroy
      ],
      :product_warranties_attributes => [
        :id,
        :purchase_sale_detail_id,
        :product_id,
        :serial,
        :created_at,
        :_destroy
      ]
    )
  end
end