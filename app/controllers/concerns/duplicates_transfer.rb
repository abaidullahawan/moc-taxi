# frozen_string_literal: true

# Duplicate on a transfer: ?duplicate=true&id= opens the transfer form filled
# from that transfer -- the same From and To, Transfer By account and amount,
# and the narration that was typed -- to check and Create, as Duplicate does
# for a sale or purchase (VoucherPersistence#duplicate_voucher). Nothing is
# saved until then. The code, date and images are not copied: the form gives
# the copy a code and date of its own, as for a new transfer.
#
# A transfer is two rows, each pointing at the other (#transfer_counterpart):
# the TO side holds the amount as a credit, the FROM side as a debit -- or as
# max_credit / max_debit when it was over the max-pay setting. Either row can
# be the one duplicated.
#
# Included by the payments, ledger books and staff ledger books controllers.
module DuplicatesTransfer
  extend ActiveSupport::Concern

  private

  # The transfer form's record. `side` is the column naming each side's
  # account or party; the form posts the FROM one as `status`. `shared` are
  # columns both rows carry (the ledgers' Transfer By account).
  def transfer_form_object(side:, shared: [])
    klass = @model_name.constantize
    return klass.new unless params[:duplicate].present? && params[:id].present?

    @transfer_copy_of = klass.find(params[:id])
    duplicate_transfer(@transfer_copy_of, side: side, shared: shared)
  end

  def duplicate_transfer(source, side:, shared:)
    other = source.transfer_counterpart
    to, from = transfer_received?(source) ? [source, other] : [other, source]

    copy = source.class.new(source.attributes.slice(*shared.map(&:to_s)))
    copy[side]   = to&.public_send(side)
    copy.status  = from&.public_send(side)
    copy.credit  = [to&.credit, to&.max_credit, from&.debit, from&.max_debit].map(&:to_f).find(&:nonzero?)
    # Either row's comment holds what was typed; a row edited from the other
    # side reads "Linked update from payment #..." instead.
    copy.comment = [source, other].compact.map { |row| helpers.typed_comment(row.comment) }.find(&:present?)
    copy
  end

  def transfer_received?(row)
    row.credit.to_f.nonzero? || row.max_credit.to_f.nonzero?
  end
end
