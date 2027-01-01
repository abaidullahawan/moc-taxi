class PurchaseSaleDetail < ApplicationRecord
  # Amounts are DECIMAL in MySQL, Float in Ruby.
  include FloatAmounts

  def self.next_voucher_number
    max = maximum(:id)
    max.present? ? max.next : 1
  end
  belongs_to :sys_user
  belongs_to :order, optional: true
  enum transaction_type: %i[Purchase Sale SaleReturn PurchaseReturn InWard OutWard InwardReturn OutWardReturn ReSaleDeal NewSaleDeal]
  enum status: %i[Clear Order UnClear]
  enum deposit_type: {
    'Monthly Installment': 'Monthly Installment',
    'Six Month Installment': 'Six Month Installment',
    Token: 'Token',
    Bayana: 'Bayana',
    Development_charges: 'Development_charges',
    Possession: 'Possession',
    Transfer_fee: 'Transfer_fee',
    File_charges: 'File_charges',
    'Digging Amount': 'Digging Amount',
    'Down Payment': 'Down Payment',
    'At Grey Structure': 'At Grey Structure',
    'Plot Allotment': 'Plot Allotment'
  }, _prefix: true
  has_many :payments, as: :paymentable, dependent: :destroy
  has_many_attached :purchase_sale_images
  has_one :ledger_book, dependent: :destroy
  has_many :salary_details, dependent: :destroy
  belongs_to :staff, optional: true
  has_many :purchase_sale_items, dependent: :destroy
  has_many :expense_entries, as: :expenseable, dependent: :destroy
  accepts_nested_attributes_for :purchase_sale_items,reject_if: :check_rejectable?, allow_destroy: true
  accepts_nested_attributes_for :expense_entries,reject_if: :check_expense_rejectable?, allow_destroy: true
  belongs_to :account
  has_many :product_warranties, dependent: :destroy
  accepts_nested_attributes_for :product_warranties,reject_if: :all_blank, allow_destroy: true
  enum with_gst: %i[false true]
  has_paper_trail ignore: [:updated_at]
  has_many :follow_ups, as: :followable, dependent: :destroy
  has_many :links, as: :linkable
  has_many :contacts, as: :contactable, dependent: :destroy
  has_many :purchase_sale_hotel_details, -> { order(:position, :id) },
           dependent: :destroy, inverse_of: :purchase_sale_detail
  accepts_nested_attributes_for :links, reject_if: :all_blank, allow_destroy: true
  accepts_nested_attributes_for :follow_ups, allow_destroy: true
  accepts_nested_attributes_for :contacts, allow_destroy: true
  accepts_nested_attributes_for :purchase_sale_hotel_details,
                                allow_destroy: true,
                                reject_if: proc { |attrs| attrs["details"].blank? }
  accepts_nested_attributes_for :sys_user

  before_validation :prune_blank_hotel_detail_rows
  before_validation :sync_legacy_hotel_columns_from_details
  before_validation :assign_hotel_detail_positions

  after_create :modify_account_balance
  after_update :update_account_balance
  after_destroy :delete_account_balance
  before_create :generate_guid

  scope :commission_status_eq, ->(status) {
    case status.to_s
    when 'paid'
      where('purchase_sale_details.staff_id IS NOT NULL AND COALESCE(purchase_sale_details.carriage, 0) > 0')
    when 'unpaid'
      where('purchase_sale_details.staff_id IS NULL OR COALESCE(purchase_sale_details.carriage, 0) <= 0')
    else
      all
    end
  }

  # Routes list: lines store driver name/phone on purchase_sale_items.size_2 / size_3.
  scope :taxi_driver_staff_id_eq, lambda { |staff_id|
    staff = Staff.driver_active_staff.find_by(id: staff_id)
    next none unless staff

    rel = joins(:purchase_sale_items).where(purchase_sale_items: { size_2: staff.name })
    if staff.phone.present?
      rel = rel.where(purchase_sale_items: { size_3: staff.phone })
    end
    rel.distinct
  }

  def self.ransackable_scopes(_auth_object = nil)
    [:commission_status_eq, :taxi_driver_staff_id_eq]
  end

  def check_rejectable?(attributes)
    if attributes['product_id'].blank? && attributes['item_id'].blank?
      return true
    else
      return false
    end
  end

  def check_expense_rejectable?(attributes)
    if attributes['amount'].blank? && attributes['expense_type_id'].blank? && attributes['account_id'].blank?
      return true
    else
      return false
    end
  end

  def seed_hotel_details_from_legacy!
    return if purchase_sale_hotel_details.any?

    if makkah_hotel.present?
      purchase_sale_hotel_details.build(city: "makkah", details: makkah_hotel, position: 0)
    end
    if madinah_hotel.present?
      purchase_sale_hotel_details.build(city: "madinah", details: madinah_hotel, position: 1)
    end
  end

  def ensure_default_hotel_detail_rows!
    seed_hotel_details_from_legacy!
    active = purchase_sale_hotel_details.reject(&:marked_for_destruction?)
    purchase_sale_hotel_details.build(city: "makkah", position: 0) if active.none? { |h| h.city == "makkah" }
    purchase_sale_hotel_details.build(city: "madinah", position: 1) if active.none? { |h| h.city == "madinah" }
  end

  def active_hotel_details
    if association(:purchase_sale_hotel_details).loaded? || purchase_sale_hotel_details.exists?
      purchase_sale_hotel_details.select { |h| h.details.present? }
    else
      []
    end
  end

  def update_account_balance
    if self.transaction_type=="Purchase" || self.transaction_type == 'InWard' || transaction_type.eql?('SaleReturn')
      if self.account_id?

        self.payments.update_all(account_id: self.account_id,debit:self.amount.to_f,comment: "Edit Purchase Voucher #"+self.id.to_s+"  ||  "+self.updated_at.strftime("%d/%b/%y at %I:%M%p"))
        # account = self.payments.first.account
        # total_balance = account.payments.sum(:credit)-account.payments.sum(:debit)
        # account.update(amount: total_balance)

        # balance=0
        # Payment.where(account_id: self.account_id).each do |lb|
        #   balance=balance+lb.credit.to_f-lb.debit.to_f
        #   if lb.amount!=balance
        #     lb.amount=balance
        #     lb.save!
        #   end
        # end
        # self.payments.first.account.update(amount:balance)
      end
    else
      if self.account_id?
        self.payments.update_all(account_id: self.account_id,credit:self.amount.to_f,comment: "Edit Sale Voucher #"+self.id.to_s+"  ||  "+self.updated_at.strftime("%d/%b/%y at %I:%M%p"))

        # account = self.payments.first.account
        # total_balance = account.payments.sum(:credit)-account.payments.sum(:debit)
        # account.update(amount: total_balance)

        # balance=0
        # Payment.where(account_id: self.account_id).each do |lb|
        #   balance=balance+lb.credit.to_f-lb.debit.to_f
        #   if lb.amount!=balance
        #     lb.amount=balance
        #     lb.save!
        #   end
        # end
        # self.payments.first.account.update(amount:balance)
      end
    end

    if ledger_book
      discount = discount_price.to_i
      if sys_user.user_group != 'Supplier' && (transaction_type.eql?('Sale') || transaction_type.eql?('OutWard'))
        ledger_book.update(sys_user_id: sys_user_id, debit: total_bill.to_f-(discount+vat),
                           credit: amount.to_f, account_id: account_id)
      else
        ledger_book.update(sys_user_id: sys_user_id, debit: amount.to_f, credit: total_bill.to_f-(discount+vat), account_id: account_id)
      end

      # balance = self&.sys_user&.opening_balance.to_f+(self&.sys_user&.ledger_books.sum(:credit)-self&.sys_user&.ledger_books.sum(:debit))
      # self.sys_user.update(balance: balance)

      # balance=self.ledger_book.sys_user.opening_balance.present? ? self.ledger_book.sys_user.opening_balance : 0
      # LedgerBook.where(sys_user_id: self.sys_user_id).each do |lb|
      #   balance=(balance+lb.credit.to_f)-lb.debit.to_f
      #   if lb.balance!=balance
      #     lb.balance=balance
      #     lb.save!
      #   end
      # end
    end
  end
  def delete_account_balance
  end

  def modify_account_balance
    if PosSetting&.first&.extra_settings&.try(:[], 'taxi').present?
      self.links.create(qrcode: PosSetting.first.website.to_s+"/taxi/purchase_sale_details/"+self.id.to_s+"?"+"receivable="+PosSetting.first.company_mask.to_s+"&pdf=true")
    end
    return unless account_id? && !PosSetting.last&.sys_type.eql?('Dealer')

    comment = "#{transaction_type.capitalize} Voucher ##{id} || #{created_at.strftime('%d/%b/%y at %I:%M%p')}"
    case transaction_type
    when 'Purchase', 'InWard','SaleReturn'
      payments.create(account_id: account_id, debit: amount.to_f, comment: comment)
    when 'OutWard'
      payments.create(account_id: account_id, credit: amount.to_f, comment: comment)
    else
      payments.create(account_id: account_id, credit: amount.to_f, comment: comment)
    end
  end

  def purchase_item_per_cost
    if purchase_sale_items.present?
      avg_carriage_loading = 0
      purchase_sale_item=purchase_sale_items.first
      quantity=purchase_sale_item.remaining_quantity.to_f
      cost_price=purchase_sale_item.cost_price.to_f
      expenses=self.expense_entries.sum(:amount)
      if carriage.to_f>0 || loading.to_f>0 || expenses>0
        avg_carriage_loading = (expenses+carriage.to_f+loading.to_f)/purchase_sale_item.remaining_quantity
      end
      return (cost_price+avg_carriage_loading).round(2),quantity
    else
      return 0,0
    end
  end
  def purchase_item_quantity
    if purchase_sale_items.present?
      purchase_sale_item=purchase_sale_items.first
      quantity=purchase_sale_item.quantity.to_f
      return quantity
    else
      return 0
    end
  end

  def purchase_item_measurement_quantity
    if purchase_sale_items.present?
      purchase_sale_item=purchase_sale_items.first
      quantity=0.1
      quantity=purchase_sale_items.first.item.measurement_quantity.to_f if purchase_sale_item.item.present?
      return quantity
    else
      return 1
    end
  end

  def purchase_sale_items_quantities
    purchase_sale_items.present? ? purchase_sale_items.sum(:quantity) : 0
  end

  def purchase_sale_items_names_and_quantity
    if purchase_sale_items.present?
      product_detail=[]
      purchase_sale_items.each do |item|
        if item.product_id.present?
          product_detail << [item&.product&.title, item.quantity, item.sale_price, item.total_sale_price, item.expiry_date, item.cost_price, item.total_cost_price, item.extra_expence,item&.product&.item_type&.title,item.purchase_sale_type,item.gst_amount,item&.product&.marla,item&.product&.square_feet]
        elsif item.item_id.present?
          product_detail << [item&.item&.title, item.quantity, item.sale_price, item.total_sale_price, item.expiry_date, item.cost_price, item.total_cost_price, item.extra_expence, item&.item&.item_type&.title,item.purchase_sale_type,item.gst_amount]
        end
      end
      # product_quantity=purchase_sale_items.group(:product_id).sum(:quantity)
      # product_quantity.each do |product|
      #   product_detail << [Product.find(product.first).title,  product.last] if product.first
      # end
      # product_quantity=purchase_sale_items.group(:item_id).sum(:quantity)
      # product_quantity.each do |product|
      #   product_detail << [Item.find(product.first).title,  product.last] if product.first
      # end
      return product_detail
    else
      return 0
    end
  end

  def staff_full_name
    self.staff.full_name if staff.present?
  end

  def generate_guid
    self.guid = SecureRandom.hex(6)
    generate_guid if PurchaseSaleDetail.exists?(guid: guid)
  end

  private

  def sync_legacy_hotel_columns_from_details
    rows = purchase_sale_hotel_details.reject(&:marked_for_destruction?)
    return if rows.empty?

    makkah_rows = rows.select { |h| h.city == "makkah" }
    madinah_rows = rows.select { |h| h.city == "madinah" }
    other_rows = rows.select { |h| h.city == "other" }

    self.makkah_hotel = makkah_rows.map { |h| h.details.to_s.strip }.reject(&:blank?).join("\n\n")
    madinah_text = madinah_rows.map { |h| h.details.to_s.strip }.reject(&:blank?)
    other_text = other_rows.map { |h| h.details.to_s.strip }.reject(&:blank?)
    self.madinah_hotel = (madinah_text + other_text).join("\n\n")
  end

  def assign_hotel_detail_positions
    purchase_sale_hotel_details.reject(&:marked_for_destruction?).each_with_index do |row, index|
      row.position = index
    end
  end

  def prune_blank_hotel_detail_rows
    purchase_sale_hotel_details.each do |row|
      next if row.marked_for_destruction?
      next if row.details.present?

      if row.persisted?
        row.mark_for_destruction
      else
        purchase_sale_hotel_details.delete(row)
      end
    end
  end
end
