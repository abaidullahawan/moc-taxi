# frozen_string_literal: true

module SystemOperator
  module InvoicesHelper
    # Money on an invoice always shows two decimals ("10,000.00", not "10,000.0").
    def money(value)
      number_with_precision(value.to_f, precision: 2, delimiter: ',', separator: '.')
    end
  end
end
