class City < ApplicationRecord
  acts_as_paranoid
  has_many :contacts

  has_paper_trail ignore: [:updated_at]

  before_validation :normalize_title

  validates :title, presence: true
  validate :title_must_be_unique

  CONTACT_TYPE_ORDER = %w[SysUser Staff Lead Sale Purchase SaleReturn PurchaseReturn PurchaseSaleDetail].freeze

  def sys_users
    SysUser.joins(:contact).where(contacts: { city_id: id })
  end

  def staffs
    Staff.joins(:contact).where(contacts: { city_id: id })
  end

  def leads
    Lead.joins(:contact).where(contacts: { city_id: id })
  end

  # Invoices with a contact in this city, one relation per invoice table.
  def vouchers
    VoucherQuery.headers.map { |bills| bills.joins(:contacts).where(contacts: { city_id: id }).distinct }
  end

  def contact_counts_by_type
    contacts.group(:contactable_type).count
  end

  private

  def normalize_title
    self.title = title.squish if title.present?
  end

  def title_must_be_unique
    return if title.blank?

    scope = City.where('LOWER(title) = ?', title.downcase)
    scope = scope.where.not(id: id) if persisted?

    errors.add(:title, :city_already_exists, message: 'City already exists') if scope.exists?
  end
end
