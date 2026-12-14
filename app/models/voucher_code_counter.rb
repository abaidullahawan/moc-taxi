# frozen_string_literal: true

# The last number issued for each voucher code document
# (PosSetting::VOUCHER_CODE_DOCUMENTS). A counter rather than MAX + 1 over the
# vouchers, so a number is never issued twice: purging the newest voucher would
# hand its number out again.
class VoucherCodeCounter < ApplicationRecord
  # One atomic statement, run inside the voucher's save: the row stays locked
  # until the save commits, so two tills saving at once take a number each, and
  # a save that fails gives its number back.
  def self.next_number(document)
    upsert({ document: document, last_number: 1 }, on_duplicate: Arel.sql('last_number = last_number + 1'))
    current_number(document)
  end

  def self.current_number(document)
    where(document: document).pick(:last_number).to_i
  end
end
