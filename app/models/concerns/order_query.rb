# frozen_string_literal: true

# Orders across both sides since the order split (SaleOrder / PurchaseOrder),
# for readers that used to ask the one `orders` table: dashboard counts, report
# totals, per-type lists. The order screens themselves work on one side each.
# VoucherQuery does the same for the invoices.
module OrderQuery
  module_function

  def models
    [SaleOrder, PurchaseOrder]
  end

  # The side a legacy transaction_type belongs to: Sale and Outward are sale
  # orders, Purchase and Inward purchase orders.
  def model_for(transaction_type)
    SaleOrder.transaction_types.key?(transaction_type.to_s) ? SaleOrder : PurchaseOrder
  end

  def of_type(transaction_type)
    model_for(transaction_type).where(transaction_type: transaction_type)
  end

  # A number added up over both sides: OrderQuery.total { |orders| orders.count }
  def total(&block)
    models.sum(&block)
  end

  # A grouped result ({ key => number }) added up over both sides.
  def merged
    models.each_with_object(Hash.new(0)) do |model, acc|
      yield(model).each { |key, value| acc[key] += value }
    end
  end
end
