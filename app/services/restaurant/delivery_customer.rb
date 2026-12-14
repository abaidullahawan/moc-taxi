# frozen_string_literal: true

module Restaurant
  # A delivery's phone, name and address, kept as a customer (SysUser +
  # Contact) so the next order from that number finds them, and the order is
  # booked to them.
  #
  #   * the cashier picked a customer of their own (not the walk-in one): that
  #     customer is kept, and takes the phone where they have none
  #   * otherwise the customer whose contact has this phone (mobile, home or
  #     office; spaces, dashes and a +92 / 0 prefix ignored) is the order's
  #   * no one has it: a new Customer is made, named as typed (by the phone when
  #     no name was given)
  #
  # The name and address typed replace the customer's: the till fills both in
  # from the saved customer (orders#customers), so a difference is a correction.
  #
  # Runs when the cart is saved (OrdersController#create / #items), inside its
  # transaction. Nothing happens for a non-delivery order or a blank phone.
  #
  #   Restaurant::DeliveryCustomer.call(order: order, name: 'Ali')
  class DeliveryCustomer
    PHONE_COLUMNS = %w[mobile home office].freeze

    def self.call(...)
      new(...).call
    end

    # The number without its country / trunk prefix and punctuation:
    # 03001234567 and +92 300 1234567 are both 3001234567.
    def self.national_number(phone)
      phone.to_s.gsub(/\D/, '').sub(/\A(?:0092|92|0)/, '')
    end

    # Customers' contacts (not the walk-in one's, not a deleted customer's)
    # whose mobile, home or office number is this one -- or, partial: true,
    # holds what has been typed so far. Newest first.
    def self.contacts_with_phone(phone, partial: false)
      number = national_number(phone)
      cleaned = lambda do |column|
        "REPLACE(REPLACE(REPLACE(REPLACE(REPLACE(contacts.#{column}, ' ', ''), '-', ''), '+', ''), '(', ''), ')', '')"
      end
      # number is digits only, so needs no LIKE escaping.
      match = PHONE_COLUMNS.map do |column|
        partial ? "#{cleaned.call(column)} LIKE :pattern" : "RIGHT(#{cleaned.call(column)}, #{number.length}) = :number"
      end.join(' OR ')
      Contact.where(contactable_type: 'SysUser')
             .joins('INNER JOIN sys_users ON sys_users.id = contacts.contactable_id AND sys_users.deleted_at IS NULL')
             .where.not(contactable_id: BillOrder.walk_in_customer&.id)
             .where(match, number: number, pattern: "%#{number}%")
             .order(id: :desc)
    end

    # Customers (not the walk-in one) whose name holds what has been typed,
    # those it starts first.
    def self.customers_named(name, limit: 6)
      term = name.to_s.squish
      return [] if term.length < 2

      SysUser.where(user_group: %w[Customer Both]).where.not(id: BillOrder.walk_in_customer&.id)
             .where('sys_users.name LIKE ?', "%#{SysUser.sanitize_sql_like(term)}%")
             .includes(:contact).order(id: :desc).limit(40).to_a
             .sort_by { |customer| [customer.name.to_s.downcase.start_with?(term.downcase) ? 0 : 1, customer.name.to_s.downcase] }
             .first(limit)
    end

    # Whether one of contact's numbers is phone.
    def self.same_number?(contact, phone)
      number = national_number(phone)
      number.present? && PHONE_COLUMNS.any? { |column| national_number(contact[column]) == number }
    end

    def initialize(order:, name: nil)
      @order = order
      @name = name.to_s.squish.presence
      @phone = order.try(:delivery_phone).to_s.strip
      @address = order.try(:delivery_address).to_s.strip.presence
    end

    # The order's customer afterwards, or nil when there was nothing to do.
    def call
      return unless @order.delivery? && Order.delivery_details? && digits.length >= 7

      customer = picked_customer || customer_with_phone || new_customer
      customer.update!(name: @name) if @name && customer.name != @name
      remember_contact(customer)
      @order.update!(customer: customer) unless @order.sys_user_id == customer.id
      customer
    end

    private

    def digits
      @digits ||= @phone.gsub(/\D/, '')
    end

    def walk_in
      @walk_in ||= BillOrder.walk_in_customer
    end

    def picked_customer
      customer = @order.customer
      customer if customer && customer != walk_in
    end

    def customer_with_phone
      return if self.class.national_number(@phone).length < 7

      self.class.contacts_with_phone(@phone).first&.contactable
    end

    def new_customer
      SysUser.create!(name: @name || @phone, code: next_code, user_group: 'Customer', status: 'Active',
                      user_type_id: walk_in&.user_type_id || UserType.order(:id).pick(:id),
                      opening_balance: 0)
    end

    # The customer form's code (pos/sys_users/_form): AGC- and the next id.
    def next_code
      number = SysUser.with_deleted.maximum(:id).to_i + 1
      number += 1 while SysUser.with_deleted.exists?(code: format('AGC-%04d', number))
      format('AGC-%04d', number)
    end

    def remember_contact(customer)
      contact = customer.contact || customer.build_contact
      contact.mobile = @phone if contact.mobile.blank? && contact.home.blank? && contact.office.blank?
      contact.address = @address if @address
      contact.save! if contact.new_record? || contact.changed?
    end
  end
end
