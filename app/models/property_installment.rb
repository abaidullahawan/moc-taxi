class PropertyInstallment < ApplicationRecord
  belongs_to :property_plan
  enum due_status: %i[Unpaid Paid]
  enum payment_method: %i[Cash Cheque PO DD Adjustment]

  enum installment_type: {
    'Down Payment': 'Down Payment',
    'Digging Amount': 'Digging Amount',
    'At Grey Structure': 'At Grey Structure',
    'Possession': 'Possession',
    'Monthly Installment': 'Monthly Installment',
    'Six Month Installment': 'Six Month Installment',
    'Balloon Payment': 'Balloon Payment'
  }, _prefix: true

  has_paper_trail ignore: [:updated_at]
end
