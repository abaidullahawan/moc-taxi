# frozen_string_literal: true

# Cities Controller
class V2::Zerobase::PdfTemplatesController < ApplicationController
    include PdfCsvGeneralMethod

    before_action :check_access
    before_action :set_per_page_pagination, only: %i[index]
    before_action :set_basic_data
    before_action :set_model_object, only: %i[show edit update destroy load_defaults]

    def index
        
        @options_for_select = @model_name.constantize.all
        @options_for_archive_select = @model_name.constantize.only_deleted

        # Prepare query with product count using Ransack
        @q = @model_name.constantize
            .ransack(params[:q])
        @deleted = @model_name.constantize.only_deleted.ransack(params[:d], search_key: :d)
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

        # Elements filed under each template, for the "Elements" column. One
        # grouped count for the whole page rather than a query per row, and
        # keyed by id so two templates sharing a title cannot report each
        # other's total.
        @element_counts = PdfTemplateElement.group(:pdf_template_id).count

        @deleted_total=@deleted.result.count
        @model_listing_total=@q.result.count

        # Handle downloads and exports
        download_csv_file(table_name: @table_name, method_name: 'index', controller_name: "#{@table_name}_controller") if request[:csv].present?
        download_pdf_file(table_name: @table_name, method_name: 'index', controller_name: "#{@table_name}_controller") if params[:pdf].present?
        send_email_file if params[:email].present?
        export_file if params[:export_data].present?  
        @company_type = super_admin_company_name
        pdf_paths = export_file_paths(:pdf, "#{@table_name}_controller")
        csv_paths = export_file_paths(:csv, "#{@table_name}_controller")

        @all_files = (pdf_paths + csv_paths)
        .sort_by { |path| File.mtime(path) }
        .reverse
        .map { |path| File.basename(path) }

    end






    def show
        @versions = PaperTrail::Version
            .where(item_type: @model_name, item_id: @model_object.id)
            .order(created_at: :desc)
            .limit(20)

        user_ids = @versions.pluck(:whodunnit).uniq.compact
        users = User.where(id: user_ids).pluck(:id, :name)
        @user_list = users.to_h
    end


    def new
        @model_object = @model_name.constantize.new
    end


    def edit
        
    end

    def load_defaults
        respond_to do |format|
            format.js { render :edit } # looks for edit.js.erb
        end
    end

    def create
        @model_object = @model_name.constantize.new(model_object_params)  
         @model_object.default_content = {
            title: @model_object.title,
            method_name: @model_object.method_name,
            content: @model_object.content,
            comment: @model_object.comment,
            extra_settings: @model_object.extra_settings,
            instruction: @model_object.instruction
        }
        begin
        @model_object.save!
        respond_to do |format|
            format.html { redirect_to send("v2_#{@pos_setting_sys_type_downcase}_#{@table_name}_url"), notice: "#{@model_name.underscore.humanize} was successfully created." }
            format.json { render :show, status: :created, location: @model_object }
        end
        rescue ActiveRecord::RecordInvalid => e
        respond_to do |format|
            format.js { render :create_error}
            format.html { redirect_to send("v2_#{@pos_setting_sys_type_downcase}_#{@table_name}_path"), alert: @model_object.errors.full_messages.join(", ") }
        end
        end
    end


    def update    
        begin
        @model_object.update!(model_object_params)
        
        respond_to do |format|
            format.html { redirect_to send("v2_#{@pos_setting_sys_type_downcase}_#{@table_name}_url"), notice: "#{@model_name.underscore.humanize} was successfully updated." }
            format.json { render :show, status: :ok, location: @model_object }
        end
        rescue ActiveRecord::RecordInvalid => e
        respond_to do |format|
            format.js { render :update_error}
            format.html { redirect_to send("v2_#{@pos_setting_sys_type_downcase}_#{@table_name}_path"), alert: @model_object.errors.full_messages.join(", ") }
        end
        end
    end


    def destroy
        begin
            @model_object.destroy! unless @model_object.deleted?
            respond_to do |format|
                flash.now[:notice] = "#{@model_name.underscore.humanize} was successfully Deleted."
                format.js
                format.html { redirect_to send("v2_#{@pos_setting_sys_type_downcase}_#{@table_name}_url"), notice: "#{@model_name.underscore.humanize} was successfully Deleted." }
                format.json { render :show, status: :ok, location: @model_object }
            end
        rescue ActiveRecord::RecordInvalid => e
            respond_to do |format|
                flash.now[:alert] = @model_object.errors.full_messages.join(", ")
                format.js { render :update_error}
                format.html { redirect_to send("v2_#{@pos_setting_sys_type_downcase}_#{@table_name}_path"), alert: @model_object.errors.full_messages.join(", ") }
            end
        end
    end  

    def restore
        @model_object = @model_name.constantize.only_deleted.find(params[:id])
        @model_object.restore!

        respond_to do |format|
            flash.now[:notice] = "#{@model_name.underscore.humanize} was successfully Restored."
            format.js
            format.html { redirect_to send("v2_#{@pos_setting_sys_type_downcase}_#{@table_name}_url"), notice: "#{@model_name.underscore.humanize} was successfully Restored." }
            format.json { render :show, status: :ok, location: @model_object }
        end
    end

    def really_destroy
        @model_object = @model_name.constantize.only_deleted.find(params[:id])
        @model_object.really_destroy!

        respond_to do |format|
            flash.now[:notice] = "#{@model_name.underscore.humanize} was deleted permanently."
            format.js
            format.html { redirect_to send("v2_#{@pos_setting_sys_type_downcase}_#{@table_name}_url"), notice: "#{@model_name.underscore.humanize} was deleted permanently." }
            format.json { render :show, status: :ok, location: @model_object }
        end
    end  

    private

    # Use callbacks to share common setup or constraints between actions.
    def set_model_object
        # with_deleted: a repeated DELETE for a row already gone must not 404, or
        # crm_scaffold.js falls back to a real POST and flashes on the next page.
        @model_object = @model_name.constantize.with_deleted.find(params[:id])
    end

    def set_basic_data
        @table_name = 'pdf_templates'
        @object_name = 'pdf_template'
        @model_name = 'PdfTemplate'
    end

    # Never trust parameters from the scary internet, only allow the white list through.
    def model_object_params
        # extra_settings is a json column edited as text -- see
        # ApplicationController#coerce_json_params! for why it needs parsing back
        # before assignment. `content` is the template body (HTML/ERB), not json.
        coerce_json_params!(
            params.require(@object_name).permit(
                :title,
                :code,
                :comment,
                :method_name,
                :table_name,
                :field,
                :instruction,
                :extra_settings,
                :default_content,
                :content
            ),
            :extra_settings
        )
    end

    # def send_email_file
    #     EmailJob.perform_later(@q.result.as_json, 'cities/index.pdf.erb', params[:email_value],
    #                             params[:email_choice], params[:subject], params[:body],
    #                             current_user, "Cities-Total-#{@q.result.count}-#{DateTime.now.strftime('%d-%m-%Y-%H-%M')}")
    #     flash[:notice] = if params[:email_value].present?
    #                         "Email has been sent to #{params[:email_value]}"
    #                     else
    #                         "Email has been sent to #{current_user.email}"
    #                     end
    #     redirect_to cities_path
    # end

    def export_file
        export_data("#{@model_name}")
    end
end