# frozen_string_literal: true

# Sales → Damage / Settlement: damaged goods taken back from a customer, or an
# amount settled with them. See V2::Pos::SettlementsController.
class V2::Pos::SaleSettlementsController < V2::Pos::SettlementsController
  private

  def settlement_direction
    'sale'
  end
end
