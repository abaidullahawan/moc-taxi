# frozen_string_literal: true

# BulkImports Controller
class BulkImportsController < ApplicationController
  include V2::Concerns::LeadsDashboardStats # get_leads_scope_for_role
  require 'csv'

  def bulk_import_data
    table_name = params[:bulk_import][:table_name]
    return bulk_import_leads(params[:bulk_import][:file]) if table_name == 'Lead'

    csv = parse_uploaded_csv(params[:bulk_import][:file])
    return redirect_back_or_to(root_path) if csv.nil?
    return bulk_import_for_crm if table_name == 'CRM'

    import_mapping_fields = ImportMapping.find_by(table_name: table_name).included_fields
    if import_mapping_fields.eql? csv.headers
      csv.each do |row|
        data = row.to_h.reject { |k| k == 'id' }
        if row.values_at('id')[0].present?
          object = table_name.constantize.find_by(id: row.values_at('id'))
          object.update(data) if object.present?
        else
          table_name.constantize.find_or_create_by(data)
        end
        flash[:notice] = 'The record is updated successfully.'
      end
    else
      flash[:alert] = 'The template of given file is invalid.'
    end
    redirect_to request.referrer
  end

  def bulk_import_sys_user
    table_name = params[:bulk_import][:table_name]
    csv_text = File.read(params[:bulk_import][:file]).force_encoding('ISO-8859-1').encode('utf-8', replace: nil)
    csv = CSV.parse(csv_text, headers: true)

    if ["id", "code", "name", "balance", "Date(YYYY,MM,DD)" ,"Debit" , "Credit", "Comment"].eql? csv.headers
      csv.each do |row|
        data = row.to_h.reject { |k| k == 'id' }
        if row.values_at('id')[0].present?
          if row['Date(YYYY,MM,DD)'].present?
            datetime = DateTime.strptime(row['Date(YYYY,MM,DD)'], "%Y,%m,%d")
          else
            datetime = DateTime.now 
          end
          if row['Debit'].present? or row['Credit'].present?
            @ledger_book = LedgerBook.new(sys_user_id: row['id'], debit: row['Debit'], credit: row['Credit'], comment: row['comment'], created_at: datetime, updated_at: datetime, account_id: Account.first)
            balance = if LedgerBook.where(sys_user_id: row['id']).present?
              LedgerBook.where(sys_user_id: row['id']).last.balance
            else
              (SysUser.find(row['id']).present? ? SysUser.find(row['id']).opening_balance : 0)
            end
            balance = (balance.to_i + row[:credit].to_i) - row[:debit].to_i
            @ledger_book.status = ''
            @ledger_book.balance = balance if !(@ledger_book.max_credit.present? || @ledger_book.max_debit.present?)
            if @ledger_book.save
              UserLedgerBookJob.perform_later(current_user.superAdmin&.company_type, @ledger_book.sys_user_id)
              PaymentBalanceJob.set(wait: 1.minutes).perform_later(current_user.superAdmin.company_type)
              @ledger_book.modify_account_balance
            end
          end
      
      
        else
          table_name.constantize.find_or_create_by(data)
        end
        flash[:notice] = 'The record is updated successfully.'
      end
    else
      flash[:alert] = 'The template of given file is invalid.'
    end
    redirect_to request.referrer
  end

  def bulk_delete_data
    if params[:ids].present?
      begin
        if params[:delete_type] == 'hard'
          data = params[:table_name].constantize.only_deleted.where(id: params[:ids])
          data.find_each do |rec|
            rec.really_destroy!
          end
          render json: { status: 'ok', message: "Records permanently deleted." }
        else
          data = params[:table_name].constantize.where(id: params[:ids])
          data.destroy_all
          render json: { status: 'ok', message: "Records deleted (soft delete)." }
        end
      rescue ActiveRecord::InvalidForeignKey
        render json: { status: 'error', message: "Some records cannot be deleted due to associations." }
      rescue StandardError => e
        Rails.logger.error("Bulk delete failed: #{e.class} - #{e.message}")
        render json: { status: 'error', message: "An unexpected error occurred while deleting records." }
      end
    else
      render json: { status: 'error', message: "No IDs provided." }
    end
  end

  def bulk_restore_data
    if params[:ids].present?
      data = params[:table_name].constantize.only_deleted.where(id: params[:ids])
      data.find_each do |rec|
        rec.restore!
      end
      render json: { status: 'ok', message: "Record was successfully Restored" }
    end
  rescue ActiveRecord::InvalidForeignKey
    render json: { status: 'error', message: "Record can't be Deleted." }
  end

  def bulk_import_for_crm
    csv_text = File.read(params[:bulk_import][:file]).force_encoding('ISO-8859-1').encode('utf-8', replace: nil)
    csv = CSV.parse(csv_text, headers: true)
    headers = %w[occupation name credit_status gst ntn]
    crm_headers = %w[id number name agent_id plot_size short_details project_name client_type client_status category deal_status source]
    if crm_headers.eql? csv.headers
      csv.each do |row|
        data = row.to_h.reject { |k| k == 'id' }
        cms_data = data.slice('project_name', 'client_type', 'client_status', 'category', 'deal_status', 'source')
        data = data.excluding('project_name', 'client_type', 'client_status', 'category', 'deal_status', 'source')
        data1 = headers.zip(data.values).to_h
        code = "AGC-"+"%.4i" % (SysUser.maximum(:id).present? ? SysUser.maximum(:id).next : 1)
        data1 = data1.merge('user_type_id' => UserType.first.id,
                            'cms_data' => cms_data, 'for_crms' => true, 'code' => code)
        if row.values_at('id')[0].present?
          object = SysUser.find_by(id: row.values_at('id'))
          object.update(data1) if object.present?
        else
          SysUser.find_or_create_by(data1)
        end
        flash[:notice] = 'The record is updated successfully.'
      end
    else
      flash[:alert] = 'The template of given file is invalid.'
    end
    flash[:alert] = 'The template of given file is invalid.'
    redirect_to request.referrer
  end

  # The leads page's import. Lead has no ImportMapping row (the generic path
  # raised on nil); LeadCsv reads the columns the leads export writes, plus
  # common other spellings. LeadImportFile reads CSV, Excel, ODS, JSON, vCard...
  def bulk_import_leads(upload)
    csv = LeadImportFile.read(upload)
    result = LeadCsv.import(csv, scope: get_leads_scope_for_role)
    if result.nil?
      flash[:alert] = "No name, phone or email column was found. The first row must be the column headers " \
                      "(e.g. Name, Phone, Email). Export first to see every column the import reads."
    else
      flash[:notice] = "Leads imported: #{result.created} created, #{result.updated} updated."
      if result.failures.any?
        flash[:alert] = "#{result.failures.size} row(s) skipped - " \
                        "#{result.failures.first(5).join('; ')}#{' ...' if result.failures.size > 5}"
      end
    end
    redirect_back_or_to(root_path)
  rescue LeadImportFile::Unreadable => e
    flash[:alert] = e.message
    redirect_back_or_to(root_path)
  end

  def bulk_import_for_expense_entries
    csv_text = File.read(params[:bulk_import][:file]).force_encoding('ISO-8859-1').encode('utf-8', replace: nil)
    csv = CSV.parse(csv_text, headers: true)
    import_mapping_fields = ['id', 'amount', 'expense_id', 'expense_type_id', 'account_id', 'comment', 'created_at']

    if import_mapping_fields.eql?(csv.headers)
      csv.each do |row|
        expense_id = row['expense_id']
        date = if row['created_at']&.include?('/')
                 DateTime.strptime(row['created_at'], '%m/%d/%Y')
               else
                 row['created_at']
               end
        expense = expense_id.present? ? Expense.find_by(id: expense_id) : Expense.create(expense: 0, created_at: date, updated_at: date)

        if row['id'].present?
          object = ExpenseEntry.find_by(id: row.values_at('id'))
          if object.present?
            object.update(amount: row['amount'],
                          expense_type_id: row['expense_type_id'],
                          account_id: row['account_id'],
                          comment: row['comment'],
                          expense_id: expense&.id,
                          created_at: date,
                          updated_at: date)
          end
        else
          ExpenseEntry.create(amount: row['amount'],
                              expense_type_id: row['expense_type_id'],
                              account_id: row['account_id'],
                              comment: row['comment'],
                              expense_id: expense&.id,
                              created_at: date,
                              updated_at: date)
        end
        expense&.update(expense: expense&.expense_entries&.sum(:amount))
        flash[:notice] = 'The record is updated successfully.'
      end
    else
      flash[:alert] = 'The template of given file is invalid.'
    end
    redirect_to request.referrer
  end

  def bulk_import_tower_products
    csv_text = File.read(params[:bulk_import][:file]).force_encoding('ISO-8859-1').encode('utf-8', replace: nil)
    csv = CSV.parse(csv_text, headers: true)
    import_mapping_fields = ['ID', 'Code', 'Unit Number', 'Item type', 'Category',
                             'Sub Category', 'Cost', 'Square feet', 'Sale Price',
                             'Downpayment', 'Monthly Installment', 'No of Installments',
                             'Digging Amount', 'Grey Structure', '6 Baloon', 'Possession']

    if import_mapping_fields.eql?(csv.headers)
      csv.each do |row|
        code = row['Code'].present? ? row['Code'] : ("AGC-"+"%.4i" % (Product.maximum(:id).present? ? Product.maximum(:id).next : 1))
        if row['ID'].present?
          object = Product.find_by(id: row['ID'])
          if object.present?
            object.update(code: code,
                          title: (row['Unit Number']),
                          item_type_id: (row['Item type']),
                          product_category_id: (row['Category']),
                          product_sub_category_id: (row['Sub Category']),
                          cost: (row['Cost']), square_feet: (row['Square feet']),
                          sale: (row['Sale Price'].to_f * 225),
                          size_3: row['Sale Price'], size_9: row['Downpayment'],
                          size_2: row['Monthly Installment'], size_4: row['No of Installments'],
                          size_5: row['Digging Amount'], size_6: row['Grey Structure'],
                          size_7: row['6 Baloon'], size_8: row['Possession'])
          end
        else
          Product.create(code: code,
                         title: (row['Unit Number']),
                         item_type_id: (row['Item type']),
                         product_category_id: (row['Category']),
                         product_sub_category_id: (row['Sub Category']),
                         cost: (row['Cost']), square_feet: (row['Square feet']),
                         sale: (row['Sale Price'].to_f * 225),
                         size_3: row['Sale Price'], size_9: row['Downpayment'],
                         size_2: row['Monthly Installment'], size_4: row['No of Installments'],
                         size_5: row['Digging Amount'], size_6: row['Grey Structure'],
                         size_7: row['6 Baloon'], size_8: row['Possession'])
        end
        flash[:notice] = 'The record is updated successfully.'
      end
    else
      flash[:alert] = 'The template of given file is invalid.'
    end
    redirect_to request.referrer
  end

  private

  # Parses an uploaded import file, or sets flash[:alert] and returns nil.
  # The file input's accept=".csv" is only a picker filter: an .xlsx chosen via
  # "All files" reached CSV.parse as zip bytes and 500'd with
  # MalformedCSVError ("Illegal quoting in line 1").
  def parse_uploaded_csv(upload)
    if upload.blank?
      flash[:alert] = 'Choose a CSV file to import.'
      return nil
    end

    raw = File.binread(upload.respond_to?(:path) ? upload.path : upload)
    if raw.start_with?("PK\x03\x04".b, "\xD0\xCF\x11\xE0".b)
      flash[:alert] = 'This is an Excel file. Open it in Excel or Google Sheets, save it as ' \
                      '"CSV UTF-8 (.csv)", and import that file.'
      return nil
    end

    CSV.parse(raw.force_encoding('ISO-8859-1').encode('utf-8', replace: nil), headers: true)
  rescue CSV::MalformedCSVError => e
    flash[:alert] = "The file could not be read as CSV (#{e.message}). Export a sample to see the expected format."
    nil
  end
end
