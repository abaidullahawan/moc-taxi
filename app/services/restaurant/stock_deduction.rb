# frozen_string_literal: true

module Restaurant
  # How a billed restaurant sale takes its stock. Restaurant::BillOrder calls
  # Restaurant::StockDeduction.call(sale) inside the billing transaction, after
  # the sale and its lines are saved; anything it raises rolls the bill back.
  #
  # Today a dish is a Product and its sale line moves that product's stock
  # itself (SaleItem#create_item_stock, as on every sale), so the default
  # strategy has nothing more to do. Billing never waits on stock, which may go
  # below zero, as the FastFood business type never did
  # (VoucherIndexHelper::STOCKLESS_SYS_TYPES).
  #
  # Recipe-based deduction (one dish takes several ingredients) is not built.
  # It would be a strategy of its own -- anything that responds to .call(sale),
  # walking sale.sale_items and moving each ingredient's stock
  # (Product#update(stock:), which StockLoggable logs) -- set with:
  #
  #   Restaurant::StockDeduction.strategy = SomeRecipeStrategy
  module StockDeduction
    # The default: the sale lines already moved their products' stock.
    module SaleLines
      def self.call(_sale); end
    end

    mattr_accessor :strategy, default: SaleLines

    def self.call(sale)
      strategy.call(sale)
    end
  end
end
