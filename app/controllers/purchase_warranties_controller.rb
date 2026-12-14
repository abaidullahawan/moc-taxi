# frozen_string_literal: true

# Warranties In: serials that came in -- on a purchase, a sale return or a
# customer-side Damage / Settlement -- one row each. See
# WarrantySerialsController.
class PurchaseWarrantiesController < WarrantySerialsController
  private

  def side
    'purchase'
  end
end
