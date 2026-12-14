# frozen_string_literal: true

module Restaurant
  # Bills an open order: the order becomes a Sale invoice, the real sale. In one
  # transaction, so a failure anywhere leaves nothing behind and the order open:
  #
  #   1. the Sale, its lines copied from the order's live lines (one line per
  #      product, as VoucherSingleLinePerProduct wants), the service charge in
  #      total_bill and on its own column, a delivery's charge in total_bill
  #      and as carriage (as a sale invoice has it), the discount as
  #      discount_price
  #   2. stock: each sale line moves its product's (SaleItem#create_item_stock),
  #      then Restaurant::StockDeduction for anything more
  #   3. what was paid, on the chosen account (VoucherHeader#modify_account_balance)
  #   4. the customer's ledger entry and the bill on the Sale account
  #      (VoucherHeader#post_party_ledger!); refused past a credit limit
  #   5. the order billed and closed, pointing at the sale; its table is free
  #
  # The running balances those rows feed (the customer's, the account's, cash in
  # hand) are recomputed after the commit by the usual balance jobs, which the
  # controller queues (QueuesBalanceJobs), as for every other sale.
  #
  # paid: what the customer handed over. More than the total is change given
  # back, so the sale records the total as paid; less leaves the rest on the
  # customer's ledger.
  class BillOrder
    def self.call(...)
      new(...).call
    end

    # Also what the bill form preselects as its customer.
    def self.walk_in_customer
      id = PosSetting.first&.extra_settings.try(:[], 'customer_sale_id').presence
      SysUser.find_by(id: id) if id
    end

    def initialize(order:, user:, account:, paid:, discount_type: nil, discount_value: nil, customer: nil)
      @order = order
      @user = user
      @account = account
      @paid = paid.to_d
      @discount_type = discount_type.presence
      @discount_value = discount_value
      @customer = customer
    end

    def call
      raise Error, 'Pick the account the payment goes to' if @account.nil?
      raise Error, 'The amount paid cannot be negative' if @paid.negative?

      ApplicationRecord.transaction do
        @order.lock!
        raise Error, "Order #{@order.display_number} is #{@order.status}" unless @order.open?

        apply_bill_choices!
        lines = @order.items.live.includes(:product).to_a
        raise Error, 'There is nothing on the order to bill' if lines.empty?

        sale = build_sale(lines)
        sale.save!
        StockDeduction.call(sale)
        sale.post_party_ledger!

        @order.update!(status: 'billed', sale: sale, closed_at: Time.current, closed_by_id: @user&.id)
        sale
      end
    end

    private

    # The cashier's discount and customer replace the order's own.
    def apply_bill_choices!
      @order.discount_type = @discount_type if @discount_type
      @order.discount_value = @discount_value.to_d if @discount_value.present?
      @order.customer = @customer if @customer
      @order.save!
    end

    def party
      @order.customer || walk_in_customer or
        raise Error, 'Pick a customer, or set the walk-in customer in Settings'
    end

    # The customer a sale is booked to when none is named: the one the sale
    # form presets (PosSetting extra_settings customer_sale_id).
    def walk_in_customer
      self.class.walk_in_customer
    end

    def build_sale(lines)
      total = @order.total
      sale = Sale.new(kind: 'Sale', sys_user: party, account: @account, staff_id: @order.staff_id,
                      total_bill: (@order.subtotal + @order.service_charge_amount + @order.delivery_charge_amount).to_f,
                      service_charge: @order.service_charge_amount.to_f,
                      carriage: @order.delivery_charge_amount.to_f,
                      discount_price: @order.discount_amount.to_f,
                      amount: [@paid, total].min.to_f,
                      voucher_id: Sale.where(created_at: Time.zone.now.all_day).count + 1,
                      user_name: @user&.name, comment: "Restaurant order #{@order.display_number} · #{@order.place_label}")
      lines.group_by(&:product_id).each_value do |same|
        quantity = same.sum(&:quantity)
        line_total = same.sum(&:line_total)
        sale.sale_items.build(product_id: same.first.product_id, kind: 'Sale', purchase_sale_type: 'Sale_type',
                              quantity: quantity.to_f, sale_price: (line_total / quantity).round(2).to_f,
                              total_sale_price: line_total.to_f)
      end
      sale
    end
  end
end
