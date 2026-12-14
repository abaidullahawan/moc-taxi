# frozen_string_literal: true

# The voucher's code, "SI-0001": the prefix set for its document under POS
# settings -> Voucher Codes, then that document's running number
# (PosSetting#issue_voucher_code). Given once, on create, and kept through
# edits, archiving and restoring. No prefix, no code, and no number used up.
#
# Assigned over whatever is there, as a duplicated voucher starts as a dup of
# its source. Included per model rather than by VoucherHeader / OrderHeader:
# the legacy Order shares OrderHeader and takes no code.
#
# Two kinds of table work differently (`voucher_code <mode>`):
#
#   :typed       expenses and expense vouchers, whose forms have always saved a
#                typed code ("EXP-0007"): a prefix replaces it, and with none
#                the typed code stays.
#   :on_request  payments and the two ledgers, which also hold rows other code
#                writes -- a voucher's payment and ledger entry, a salary's
#                staff entry, an account's opening balance. Only a row whose
#                form asks, with #request_voucher_code, takes a code. Their
#                forms show a typed code but never saved it, and still don't.
module VoucherCode
  extend ActiveSupport::Concern

  MODES = %i[always typed on_request].freeze

  included do
    class_attribute :voucher_code_mode, instance_writer: false, default: :always
    before_create :assign_voucher_code
  end

  # { id => value } keyed by each record's code, else "#id", as chart labels.
  def self.keyed_by_code(klass, by_id)
    codes = if klass.column_names.include?('code')
              klass.unscoped.where(id: by_id.keys).where.not(code: [nil, '']).pluck(:id, :code).to_h
            else
              {}
            end
    by_id.transform_keys { |id| codes[id] || "##{id}" }
  end

  class_methods do
    def voucher_code(mode)
      raise ArgumentError, "voucher_code mode #{mode.inspect}" unless MODES.include?(mode)

      self.voucher_code_mode = mode
    end

    # Whether this table's lists and exports carry a Code: from the first prefix
    # set, and while it holds codes should the prefixes be cleared later. A
    # tenant with neither sees the screens and files it always did.
    def codes_in_use?
      PosSetting.first&.voucher_prefixes.present? || where.not(code: nil).exists?
    end
  end

  # How the record is named on screen, in messages and in the comments its
  # payments and ledger rows are saved with: its code, "SI-0001", else its
  # number, "#54513" (a record from before the prefix, or a tenant with none).
  def code_or_number
    (code.presence if has_attribute?(:code)) || "##{id}"
  end

  # The same where the lists show a record without a code by its day's running
  # number too, "12#54513".
  def code_or_list_number
    (code.presence if has_attribute?(:code)) || "#{try(:voucher_id)}##{id}"
  end

  # The PosSetting::VOUCHER_CODE_DOCUMENTS key, nil for a voucher with no code.
  def voucher_code_document
    self.class.name.underscore
  end

  # An :on_request row being saved from its own form. Returns the record.
  def request_voucher_code
    @voucher_code_requested = true
    self
  end

  # The second row of a two-row document, a transfer's other side: the code the
  # first row was given, and no number of its own. Called before it is saved.
  def share_voucher_code(source)
    @voucher_code_shared = true
    self.code = source.code
  end

  private

  # A tenant whose table has no code column yet (AddMoreVoucherCodes not run)
  # saves as before.
  def assign_voucher_code
    return if @voucher_code_shared || !has_attribute?(:code)
    return if voucher_code_mode == :on_request && !@voucher_code_requested

    document = voucher_code_document
    issued   = document && PosSetting.first&.issue_voucher_code(document)
    self.code = issued if issued || voucher_code_mode == :always
  end
end
