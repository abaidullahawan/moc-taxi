# frozen_string_literal: true

# Warranties Out: serials that went out -- on a sale, a purchase return or a
# supplier-side Damage / Settlement -- one row each. See
# WarrantySerialsController.
class SaleWarrantiesController < WarrantySerialsController
  private

  def side
    'sale'
  end
end
