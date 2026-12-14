class ProjectInvestmentsController < ApplicationController
  include PdfCsvGeneralMethod

   before_action :check_access
   before_action :set_project_investment, only: [:show, :edit, :update, :destroy]
   before_action :set_data, only: [:index, :new, :edit, :create]

    # GET /project
    # GET /project.json
    def index
      date_search
      @q = ProjectInvestment.includes(:project, :sys_user).ransack(params[:q])
      @project_investments = @q.result.order('project_investments.created_at desc').page(params[:page])
      @total_investment = ProjectInvestment.sum(:amount)
      download_pdf_for_project_investment if params[:pdf]
      if params[:csvin].present?
        request.format = 'csv'
        download_orders_csv_file
      end

    end

    # GET /project/1
    # GET /project/1.json
    def show
    end

    # GET /project/new
    def new
      @project_investment = ProjectInvestment.new(project_id: params[:project_id])

      return unless params[:project_id].present?

      @sys_users = Project.find(params[:project_id])&.sys_users
    end

    # GET /project/1/edit
    def edit
      @sys_users = @project_investment&.project&.sys_users
    end

    # POST /project
    # POST /project
    def create
      @project_investment = ProjectInvestment.new(project_investment_params)

      respond_to do |format|
        if @project_investment.save
          format.html { redirect_to project_investments_path, notice: 'Project Investment was successfully created.' }
          format.json { render :show, status: :created, location: @project_investment }
        else
          format.html { render :new }
          format.json { render json: @project_investment.errors, status: :unprocessable_entity }
        end
      end
    end

    # PATCH/PUT /project/1
    # PATCH/PUT /project/1.json
    def update
      respond_to do |format|
        if @project_investment.update(project_investment_params)
          format.html { redirect_to project_investments_path, notice: 'Project investment was successfully updated.' }
          format.json { render :show, status: :ok, location: @project_investment }
        else
          format.html { render :edit }
          format.json { render json: @project_investment.errors, status: :unprocessable_entity }
        end
      end
    end

    # DELETE /project/1
    # DELETE /project/1.json
    def destroy
      @project_investment.destroy
      respond_to do |format|
        format.html { redirect_to project_investments_url, notice: 'Project investment was successfully destroyed.' }
        format.json { head :no_content }
      end
    end

    def project_users
      project = Project.find(params[:project_id])
      users = project.sys_users
  
      render json: users
    end
    

    private
      # Use callbacks to share common setup or constraints between actions.
      def set_project_investment
        @project_investment = ProjectInvestment.find(params[:id])
      end


      
      def download_orders_csv_file

        headers = ['ID', 'Project', 'User', 'Amount']
    
        rows = @q.result.map do |project_investment|
          id = project_investment.id
          project = project_investment.project.name
          user = project_investment.sys_user.name
          amount = project_investment.amount
          
          [id, project, user, amount ]
        end
    
        csv_data = CSV.generate(headers: true) do |csv|
          csv << headers
          rows.each { |row| csv << row }
        end
    
        filename = "Project_Investment--#{Date.today}.csv"
        send_data csv_data, filename: filename, disposition: :attachment
      end

      

      # Only allow a list of trusted parameters through.
      def project_investment_params
        params.require(:project_investment).permit(:amount, :comment, :created_at, :sys_user_id, :project_id)
      end

      def set_data
        @projects = Project.all
        @sys_users = SysUser.all
      end

      def download_pdf_for_project_investment
        generate_pdf(@project_investments, "Investment-Total-#{@project_investments.count}-#{DateTime.now.strftime('%d-%m-%Y-%H-%M')}",
                 'pdf.html', 'A4', false, 'project_investments/index.pdf.erb')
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
  end