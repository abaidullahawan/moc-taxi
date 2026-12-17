class Maintenance < ApplicationRecord
  has_one_attached :image
  belongs_to :account, optional: true
  has_one :payment, as: :paymentable, dependent: :destroy

  after_create :sync_maintenance_payment
  after_update :sync_maintenance_payment

  validate :account_required_when_payment_amount_present

  def account_required_when_payment_amount_present
    return unless debit.to_f.positive? && account_id.blank?

    errors.add(:account_id, 'must be selected when a payment amount is entered')
  end

  def sync_maintenance_payment
    if account_id.present? && debit.to_f.positive?
      attrs = {
        account_id: account_id,
        debit: debit.to_f,
        credit: 0,
        comment: payment_comment,
        created_at: created_at
      }
      if payment.present?
        payment.update(attrs)
      else
        create_payment(attrs)
      end
    elsif payment.present?
      payment.destroy
    end
  end

  def payment_comment
    parts = [staff_name, item, product_change].compact_blank
    base = 'Maintenance'
    parts.any? ? "#{base}: #{parts.join(' / ')}" : base
  end
end