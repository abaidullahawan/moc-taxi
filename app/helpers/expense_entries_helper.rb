module ExpenseEntriesHelper
  # Purchase/sale voucher expense lines: "Voucher #123" before save uses the
  # next id (same as the "New purchase #…" header).
  def default_expense_entry_comment(voucher)
    return unless voucher

    num = voucher.persisted? ? voucher.id : PurchaseSaleDetail.next_voucher_number
    "Voucher ##{num}"
  end
end
