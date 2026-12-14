# frozen_string_literal: true

# A sale, purchase, return, damage / settlement or order under the history
# limit (HistoryLimits): whether the signed-in user may see it, and a voucher
# date they may give it. Its created_at is its Voucher date.
module HistoryDated
  extend ActiveSupport::Concern

  included do
    include HistoryReadScope

    validate :voucher_date_within_history
  end

  # Whether the user of this request may see and change the document
  # (HistoryAccess#ensure_history_access). Outside a request, or for a user
  # without a limit, always.
  def within_history?(floor = Current.history_floor)
    date = created_at_in_database || created_at
    floor.nil? || date.nil? || date >= floor
  end

  private

  # A limited user can't date a document before their floor: it would vanish
  # from their lists the moment it was saved. Only a date being set is checked,
  # so saving something else on an older document (a return booking against
  # its sale, a balance job) is never refused.
  def voucher_date_within_history
    floor = Current.history_floor
    return if floor.nil? || created_at.nil?
    return unless new_record? || will_save_change_to_attribute?(:created_at)
    return if created_at >= floor

    errors.add(:base, "Voucher date can't be before #{floor.to_date.strftime('%d %b %Y')} (your history limit)")
  end
end
