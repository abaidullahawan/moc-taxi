class CreatesController < ApplicationController
  def create
    model_class = params[:model_name].constantize

    record = model_class.new(model_params)

    record[:company_type] = super_admin_company_name

    if record.save
      render json: record, status: :created
    else
      render json: { status: 'error', errors: record.errors.full_messages }, status: :unprocessable_entity
    end
  rescue NameError
    render json: { status: 'error', message: 'Invalid model name' }, status: :bad_request
  rescue ActiveRecord::InvalidForeignKey
    render json: { status: 'error', message: 'Foreign key constraint failed' }, status: :unprocessable_entity
  end

  private

  def model_params
    # dynamically permit based on model
    model = params[:model_name].constantize
    params.require(params[:model_name].underscore.to_sym).permit(model.column_names.map(&:to_sym))
  end
end
