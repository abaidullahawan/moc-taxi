# frozen_string_literal: true

# Cities Controller
class V2::Zerobase::KeeprJournalsController < ApplicationController
    include PdfCsvGeneralMethod

    before_action :check_access
    before_action :set_per_page_pagination, only: %i[index]
    before_action :set_basic_data
    before_action :set_model_object, only: %i[show edit update destroy]
    before_action :set_form_data, only: %i[new edit create update]

    require 'tempfile'
    require 'csv'
    # GET /keepr_journals
    # GET /keepr_journals.json
    def index
        
        @options_for_select = @model_name.constantize.all
        # The shared settings index renders an Archived pane from this; without
        # it _crm_filter_bar calls .map on nil and the page 500s.
        @options_for_archive_select = @model_name.constantize.only_deleted

        @start_date = Date.today.beginning_of_month
        @end_date   = Date.today.end_of_month

        if params[:q].present?
        query = params[:q]

        @start_date = query[:created_at_gteq] if query[:created_at_gteq].present?
        @end_date   = query[:created_at_lteq].present? ? query[:created_at_lteq].to_date.end_of_day : @end_date
        @item_id    = query[:item_id_eq] if query[:item_id_eq].present?

        # Ensure params are updated with normalized end date
        query[:created_at_lteq] = @end_date if query[:created_at_lteq].present?
        end

        # Prepare query with product count using Ransack
        @q = @model_name.constantize
        .includes(:keepr_postings).ransack(params[:q])
        @deleted = @model_name.constantize.only_deleted
        .includes(:keepr_postings).ransack(params[:q])
        # Default sorting if none provided
        @q.sorts = 'id asc' if @q.sorts.empty? && @q.result.any?
        @deleted.sorts = 'id asc' if @deleted.sorts.empty? && @deleted.result.any?

        # Paginated item types result
        @model_listing = @q.result.page(params[:page]).per(@custom_pagination)
        @deleted_data = @deleted.result.page(params[:page]).per(@custom_pagination)

        # Fetch templates for CSV and PDF
        @csv_templates = CsvTemplate.where(table_name: @table_name)
        @pdf_templates = PdfTemplate.where(table_name: @table_name)

        @reports = Report.where(report_model: @table_name)

        @deleted_total=@deleted.result.count
        @model_listing_total=@q.result.count

        # Handle downloads and exports
        download_csv_file(table_name: @table_name, method_name: 'index', controller_name: 'keepr_journals_controller') if request[:csv].present?
        download_pdf_file(table_name: @table_name, method_name: 'index', controller_name: 'keepr_journals_controller') if params[:pdf].present?
        send_email_file if params[:email].present?
        export_file if params[:export_data].present?  
        @company_type = super_admin_company_name
        pdf_paths = export_file_paths(:pdf, 'keepr_journals_controller')
        csv_paths = export_file_paths(:csv, 'keepr_journals_controller')

        @all_files = (pdf_paths + csv_paths)
        .sort_by { |path| File.mtime(path) }
        .reverse
        .map { |path| File.basename(path) }

    end



    # GET /keepr_journals/1
    # GET /keepr_journals/1.json
    # GET /keepr_journals/1
    def show
        @versions = PaperTrail::Version
            .where(item_type: @model_name, item_id: @model_object.id)
            .order(created_at: :desc)
            .limit(20)

        user_ids = @versions.pluck(:whodunnit).uniq.compact
        users = User.where(id: user_ids).pluck(:id, :name)
        @user_list = users.to_h
    end

    # GET /keepr_journals/new
    def new
        @model_object = @model_name.constantize.new
    end

    # GET /keepr_journals/1/edit
    def edit
        
    end

    # POST /keepr_journals
    # POST /keepr_journals.json
    def create
        @model_object = @model_name.constantize.new(model_object_params)
        begin
        @model_object.save!
        respond_to do |format|
            format.html { redirect_to v2_route("v2_#{@pos_setting_sys_type_downcase}_#{@table_name}_url"), notice: "#{@model_name.underscore.humanize} was successfully created." }
            format.json { render :show, status: :created, location: @model_object }
        end
        rescue ActiveRecord::RecordInvalid => e
        respond_to do |format|
            format.js { render :create_error}
            format.html { redirect_to v2_route("v2_#{@pos_setting_sys_type_downcase}_#{@table_name}_path"), alert: @model_object.errors.full_messages.join(", ") }
        end
        end
    end

    # PATCH/PUT /keepr_journals/1
    # PATCH/PUT /keepr_journals/1.json
    def update    
        begin
        @model_object.update!(model_object_params)
        
        respond_to do |format|
            format.html { redirect_to v2_route("v2_#{@pos_setting_sys_type_downcase}_#{@table_name}_url"), notice: "#{@model_name.underscore.humanize} was successfully updated." }
            format.json { render :show, status: :ok, location: @model_object }
        end
        rescue ActiveRecord::RecordInvalid => e
        respond_to do |format|
            format.js { render :update_error}
            format.html { redirect_to v2_route("v2_#{@pos_setting_sys_type_downcase}_#{@table_name}_path"), alert: @model_object.errors.full_messages.join(", ") }
        end
        end
    end

    # DELETE /keepr_journals/1
    # DELETE /keepr_journals/1.json
    def destroy
        begin
            @model_object.destroy! unless @model_object.deleted?
            respond_to do |format|
                flash.now[:notice] = "#{@model_name.underscore.humanize} was successfully Deleted."
                format.js
                format.html { redirect_to v2_route("v2_#{@pos_setting_sys_type_downcase}_#{@table_name}_url"), notice: "#{@model_name.underscore.humanize} was successfully Deleted." }
                format.json { render :show, status: :ok, location: @model_object }
            end
        rescue ActiveRecord::RecordInvalid => e
            respond_to do |format|
                flash.now[:alert] = @model_object.errors.full_messages.join(", ")
                format.js { render :update_error}
                format.html { redirect_to v2_route("v2_#{@pos_setting_sys_type_downcase}_#{@table_name}_path"), alert: @model_object.errors.full_messages.join(", ") }
            end
        end
    end  
    
    def restore
        @model_object = @model_name.constantize.only_deleted.find(params[:id])
        @model_object.restore!

        respond_to do |format|
            flash.now[:notice] = "#{@model_name.underscore.humanize} was successfully Restored."
            format.js
            format.html { redirect_to v2_route("v2_#{@pos_setting_sys_type_downcase}_#{@table_name}_url"), notice: "#{@model_name.underscore.humanize} was successfully Restored." }
            format.json { render :show, status: :ok, location: @model_object }
        end
    end

    def really_destroy
        @model_object = @model_name.constantize.only_deleted.find(params[:id])
        @model_object.really_destroy!

        respond_to do |format|
            flash.now[:notice] = "#{@model_name.underscore.humanize} was deleted permanently."
            format.js
            format.html { redirect_to v2_route("v2_#{@pos_setting_sys_type_downcase}_#{@table_name}_url"), notice: "#{@model_name.underscore.humanize} was deleted permanently." }
            format.json { render :show, status: :ok, location: @model_object }
        end
    end 

    def analytics
        @reports = Report.where(report_model: @table_name)
        @type = params[:type] || 'all_time'
        case @type
        when 'weekly'
        date_limit = DateTime.current.all_week
        when 'monthly'
        date_limit = DateTime.current.all_month
        when 'yearly'
        date_limit = DateTime.current.all_year
        when 'all_time'
        date_limit = 100.years.ago.beginning_of_year..DateTime.current.end_of_year
        else
        date_limit = DateTime.current.all_day
        end


        if params[:q].present?
        params[:q][:created_at_gteq] = params[:q][:created_at_gteq].to_date.beginning_of_day if params[:q][:created_at_gteq].present?
        params[:q][:created_at_lteq] = params[:q][:created_at_lteq].to_date.end_of_day if params[:q][:created_at_lteq].present?
        @q = @model_name.constantize.ransack(params[:q])
        else
        @q = @model_name.constantize.where(created_at: date_limit).ransack(params[:q])
        end

        @tab = params[:title].present?

        @model_details = @model_name.constantize
                    .left_outer_joins(:contacts)
                    .group(:title)
                    .count


        
        respond_to do |format|
        format.js
        format.html
        end
    end

    def ledger_keepr
        @options_for_select = KeeprAccount.all
        @from = params[:q][:keepr_journal_created_at_gteq]
        @to   = params[:q][:keepr_journal_created_at_lteq]
        @account = Keepr::Account.find(params[:account])
        @q = @account.keepr_postings
                        .joins(:keepr_journal)
                        .ransack(params[:q])
        @q.sorts = 'keepr_journals.date ASC, keepr_journals.id ASC' if @q.sorts.empty? && @q.result.any?
        @reports = Report.where(report_model: @table_name)

        # Paginated item types result
        @model_listing = @q.result.page(params[:page]).per(@custom_pagination)
    end

    private

    # Use callbacks to share common setup or constraints between actions.
    def set_model_object
        # with_deleted: acts_as_paranoid hides soft-deleted rows, so re-issuing a
        # DELETE for a row that is already gone raised RecordNotFound -> 404 ->
        # crm_scaffold.js fell back to a real form POST, whose html redirect stored a
        # session flash that then appeared on the next page load.
        @model_object = @model_name.constantize.with_deleted.find(params[:id])
    end

    # The account list the posting rows pick from. Loaded once here rather than
    # inside _keepr_posting_fields, which ran Keepr::Account.all once PER ROW.
    def set_form_data
        @keepr_accounts = Keepr::Account.order(:number, :name)
    end

    def set_basic_data
        @table_name = 'keepr_journals'
        @object_name = 'keepr_journal'
        @model_name = 'KeeprJournal'
        @pos_setting = PosSetting.first
        @pos_setting_sys_type = @pos_setting.sys_type.downcase
        @display_name = @pos_setting.display_name
    end

    # Never trust parameters from the scary internet, only allow the white list through.
    def model_object_params
        params.require(@object_name).permit(:number, :subject, :note, keepr_postings_attributes: [:id, :keepr_account_id, :amount, :side, :_destroy])
    end    

    def dynamic_pdf
        @pos_setting = PosSetting.first
        request.format = 'pdf'
        respond_to do |format|
        format.html
        format.pdf do
            render pdf: 'test-dynamic-pdf',
                    template: 'keepr_journals/dynamic.pdf.erb',
                    page_size: 'A4',
                    orientation: 'Portrait',
                    margin: {
                    margin_top: @pos_setting&.pdf_margin_top.to_f,
                    margin_right: @pos_setting&.pdf_margin_right.to_f,
                    margin_bottom: @pos_setting&.pdf_margin_bottom.to_f,
                    margin_left: @pos_setting&.pdf_margin_left.to_f
                    },
                    encoding: 'UTF-8',
                    footer: {
                    right: '[page] of [topage]'
                    },
                    show_as_html: (params[:debug].present? || false)
        end
        end
    end

    def download_cities_csv_file
        @cities = @q.result
        header_for_csv = %w[Id Title Comment]
        data_for_csv = get_data_for_cities_csv
        generate_csv(data_for_csv, header_for_csv,
                    "Cities-Total-#{@cities.count}-#{DateTime.now.strftime('%d-%m-%Y-%H-%M')}")
    end

    def download_cities_pdf_file
        sort_pdfs_data
        company_type = super_admin_company_name
        file_name = "Cities-Total-#{DateTime.now.strftime('%d-%m-%Y-%H-%M')}.pdf"
        GeneratePdfJob.perform_later(@sorted_data.as_json, file_name, 'cities/index.pdf.erb', 'A4', false, company_type, @pos_setting)
        flash[:notice] = "Your PDF will start downloading shortly."
        redirect_to cities_path
    end

    def send_email_file
        EmailJob.perform_later(@q.result.as_json, 'cities/index.pdf.erb', params[:email_value],
                                params[:email_choice], params[:subject], params[:body],
                                current_user, "Cities-Total-#{@q.result.count}-#{DateTime.now.strftime('%d-%m-%Y-%H-%M')}")
        flash[:notice] = if params[:email_value].present?
                            "Email has been sent to #{params[:email_value]}"
                        else
                            "Email has been sent to #{current_user.email}"
                        end
        redirect_to cities_path
    end

    def export_file
        export_data('City')
    end

end