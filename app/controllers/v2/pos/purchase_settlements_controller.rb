# frozen_string_literal: true

# Purchase → Damage / Settlement: damaged goods sent back to a supplier, or an
# amount settled with them. See V2::Pos::SettlementsController.
class V2::Pos::PurchaseSettlementsController < V2::Pos::SettlementsController
  private

  def settlement_direction
    'purchase'
  end
end
