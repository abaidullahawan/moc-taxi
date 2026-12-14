class ProjectExpensesController < ApplicationController
   include PdfCsvGeneralMethod
    before_action :check_access
    before_action :set_project_expense, only: [:show, :edit, :update, :destroy]
    before_action :set_project, only: [:index, :new, :edit, :create]

    # GET /project
    # GET /project.json
    def index
      date_search
      @q = ProjectExpense.ransack(params[:q])
      @project_expenses = @q.result.order('project_expenses.created_at desc').page(params[:page])
      @total_expense = ProjectExpense.sum(:amount)
      download_pdf_for_project_expense if params[:pdf]
      download_orders_csv_file if params[:csvex].present?
    end

    # GET /project/1
    # GET /project/1.json
    def show
    end

    # GET /project/new
    def new
      @project_expense = ProjectExpense.new(project_id: params[:project_id])
    end

    # GET /project/1/edit
    def edit
    end

    # POST /project
    # POST /project
    def create
      @project_expense = ProjectExpense.new(project_expense_params)

      respond_to do |format|
        if @project_expense.save
          format.html { redirect_to project_expenses_path, notice: 'Project expense was successfully created.' }
          format.json { render :show, status: :created, location: @project_expense }
        else
          format.html { render :new }
          format.json { render json: @project_expense.errors, status: :unprocessable_entity }
        end
      end
    end

    # PATCH/PUT /project/1
    # PATCH/PUT /project/1.json
    def update
      respond_to do |format|
        if @project_expense.update(project_expense_params)
          format.html { redirect_to project_expenses_path, notice: 'Project expense was successfully updated.' }
          format.json { render :show, status: :ok, location: @project_expense }
        else
          format.html { render :edit }
          format.json { render json: @project_expense.errors, status: :unprocessable_entity }
        end
      end
    end

    # DELETE /project/1
    # DELETE /project/1.json
    def destroy
      @project_expense.destroy
      respond_to do |format|
        format.html { redirect_to project_expenses_url, notice: 'Project expense was successfully destroyed.' }
        format.json { head :no_content }
      end
    end

    private
      # Use callbacks to share common setup or constraints between actions.
      def set_project_expense
        @project_expense = ProjectExpense.find(params[:id])
      end

     
      def download_orders_csv_file

        headers = ['ID', 'Project', 'Type', 'Amount']
    
        rows = @q.result.map do |project_expense|
          id = project_expense.id
          project = project_expense.project.name
          type = project_expense.project_expense_type
          amount = project_expense.amount
          
          [id, project, type, amount ]
        end
    
        csv_data = CSV.generate(headers: true) do |csv|
          csv << headers
          rows.each { |row| csv << row }
        end
    
        filename = "Project-Expense--#{Date.today}.csv"
        send_data csv_data, filename: filename, disposition: :attachment
      end

      def download_pdf_for_project_expense
        generate_pdf(@project_expenses, "Cities-Total-#{@project_expenses.count}-#{DateTime.now.strftime('%d-%m-%Y-%H-%M')}",
                 'pdf.html', 'A4', false, 'project_expenses/index.pdf.erb')
      end

      # Only allow a list of trusted parameters through.
      def project_expense_params
        params.require(:project_expense).permit(:amount, :project_expense_type, :comment, :created_at, :project_id)
      end

      def set_project
        @projects = Project.all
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