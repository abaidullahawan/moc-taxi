class ProjectsController < ApplicationController
    before_action :check_access
    before_action :set_project, only: [:show, :edit, :update, :destroy]
    include ProjectsHelper
    include PdfCsvGeneralMethod

    # GET /project
    # GET /project.json
    def index
      date_search
      @q = Project.ransack(params[:q])
      @projects = @q.result.order('projects.created_at desc').page(params[:page])
      @project_expenses = Project.includes(:project_expenses).group(:id).sum(:amount)
      @project_investments = Project.includes(:project_investments).group(:id).sum(:amount)
      download_pdf_for_project if params[:pdf].present?
    end

    # GET /project/1
    # GET /project/1.json
    def show
      download_project_show_pdf_file if params[:pdf].present?
    end

    # GET /project/new
    def new
      @project = Project.new
    end

    # GET /project/1/edit
    def edit

    end

    # POST /project
    # POST /project
    def create
    @project = Project.new(project_params)
      respond_to do |format|
        if @project.save
            format.html { redirect_to projects_path, notice: 'Project was successfully created.' }
          format.json { render :show, status: :created, location: @project }
        else
          format.html { render :new }
          format.json { render json: @project.errors, status: :unprocessable_entity }
        end
      end
    end

    # PATCH/PUT /project/1
    # PATCH/PUT /project/1.json
    def update
      respond_to do |format|
        if @project.update(project_params)
          format.html { redirect_to projects_path, notice: 'Project was successfully updated.' }
          format.json { render :show, status: :ok, location: @project }
        else
          format.html { render :edit }
          format.json { render json: @project.errors, status: :unprocessable_entity }
        end
      end
    end

    # DELETE /project/1
    # DELETE /project/1.json
    def destroy
      @project.destroy
      respond_to do |format|
        format.html { redirect_to projects_url, notice: 'Project was successfully destroyed.' }
        format.json { head :no_content }
      end
    end
   

    private
      # Use callbacks to share common setup or constraints between actions.
      def set_project
        @project = Project.find(params[:id])
      end

      # Only allow a list of trusted parameters through.
      def project_params
        params.require(:project).permit(:name, :created_at, :comment, sys_user_ids: [])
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
      def download_pdf_for_project
        generate_pdf(@projects, "Project-Total-#{@projects.count}-#{DateTime.now.strftime('%d-%m-%Y-%H-%M')}",
                 'pdf.html', 'A4', false, 'projects/index.pdf.erb')
      end

      def download_project_show_pdf_file
        sorted_project_show_data
        generate_pdf(@sorted_data.as_json, 'Project_Report', 'pdf.html', 'A4', false, 'projects/show.pdf.erb')
      end
  end