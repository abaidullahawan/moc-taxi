# frozen_string_literal: true

class V2::Zerobase::SalesInvoicesController < V2::Zerobase::PurchasesController
  private

  def set_basic_data
    @table_name  = 'sales_invoices'
    @object_name = 'sales_invoice'
    @model_name  = 'Sale'
    @param_key   = 'sale'
  end

  def line_items_assoc
    :sale_items
  end

  def line_items_attributes_key
    :sale_items_attributes
  end
end
