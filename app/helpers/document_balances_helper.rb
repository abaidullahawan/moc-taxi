# frozen_string_literal: true

# The party's account around one sale / purchase document (a voucher, a return
# or an order), for its printed PDF: the balance before it, what it moved, and
# the balance after.
#
# Read from the document's own ledger entry -- the party's running balance just
# after that entry, less the entry -- rather than from the party's balance at
# print time, so a reprint after later entries still shows the figures as they
# were. A document with no ledger entry (an order with no advance) never moved
# the balance: both figures are the party's balance now.
module DocumentBalancesHelper
  Balances = Struct.new(:previous, :movement, :after)

  # nil when the document has no party.
  def document_balances(doc)
    party = doc.try(:sys_user)
    return unless party

    entry = doc.try(:ledger_book)
    after = entry&.running_balance || party.balance.to_f
    previous = entry ? after - (entry.credit.to_f - entry.debit.to_f) : after
    Balances.new(previous, after - previous, after)
  end
end
