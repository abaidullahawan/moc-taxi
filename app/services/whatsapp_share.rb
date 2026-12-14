# frozen_string_literal: true

# The message behind "Share on WhatsApp" on every sale, purchase, expense,
# payment and ledger document, and the wa.me link that opens WhatsApp with it
# already typed in.
#
# wa.me rather than WhatsappService (the Cloud API client): that needs a Meta
# business number and approved templates, and has only ever sent a hard-coded
# test string. wa.me sends from the user's own WhatsApp, needs no setup, and
# lets them read — and edit — the message before it goes.
#
# The link is addressed to the party's mobile. A record whose party has no
# number gets no link at all (see #url) — the user is told to add one instead.
class WhatsappShare
  include ActiveSupport::NumberHelper

  # Stored mobiles are a mix of "+923001234567", "923001234567" and
  # "03001234567"; wa.me only accepts the full international form.
  COUNTRY_CODE = '92'
  CURRENCY     = 'Rs'
  MAX_ITEMS    = 15

  # URL key => [model, permission modules any one of which lets a user read it].
  # The endpoint looks the model up here rather than constantizing a param.
  DOCUMENTS = {
    'order'                 => ['Order',               %w[orders]],
    'sale_order'            => ['SaleOrder',           %w[orders]],
    'purchase_order'        => ['PurchaseOrder',       %w[orders]],
    'invoice'               => ['PurchaseSaleDetail',  %w[purchase_sale_details sale_deals orders]],
    'purchase'              => ['Purchase',            %w[purchases]],
    'sale'                  => ['Sale',                %w[sales_invoices sales]],
    'sale_return'           => ['SaleReturn',          %w[sale_returns]],
    'purchase_return'       => ['PurchaseReturn',      %w[purchase_returns]],
    'cold_storage_inward'   => ['ColdStorageInward',   %w[cold_storage_inwards]],
    'cold_storage_outward'  => ['ColdStorageOutward',  %w[cold_storage_outwards]],
    'order_inward'          => ['OrderInward',         %w[order_inwards]],
    'order_outward'         => ['OrderOutward',        %w[order_outwards]],
    'expense'               => ['Expense',             %w[expenses]],
    'expense_voucher'       => ['ExpenseVoucher',      %w[expense_vouchers]],
    'expense_entry'         => ['ExpenseEntry',        %w[expense_entries expenses]],
    'expense_entry_voucher' => ['ExpenseEntryVoucher', %w[expense_entry_vouchers expense_vouchers]],
    'payment'               => ['Payment',             %w[payments]],
    'ledger_book'           => ['LedgerBook',          %w[ledger_books]],
    'staff_ledger_book'     => ['StaffLedgerBook',     %w[staff_ledger_books]]
  }.freeze

  # Documents with a header (total / discount / paid) and line items.
  VOUCHERS = %w[Order PurchaseSaleDetail Purchase Sale SaleReturn PurchaseReturn
                ColdStorageInward ColdStorageOutward OrderInward OrderOutward].freeze

  # transaction_type / kind => what the customer or supplier calls the document.
  KIND_LABELS = {
    'Sale'           => 'Sale Invoice',
    'Purchase'       => 'Purchase Invoice',
    'SaleReturn'     => 'Sale Return',
    'PurchaseReturn' => 'Purchase Return',
    'InWard'         => 'Inward Invoice',
    'OutWard'        => 'Outward Invoice',
    'InwardReturn'   => 'Inward Return',
    'OutWardReturn'  => 'Outward Return',
    'ReSaleDeal'     => 'Re-Sale Deal',
    'NewSaleDeal'    => 'Sale Deal'
  }.freeze

  # Kinds priced at sale_price (the rest at cost_price), and whose outstanding
  # amount the other party owes us.
  SALE_KINDS = %w[Sale SaleReturn OutWard Outward OutWardReturn ReSaleDeal NewSaleDeal].freeze

  def self.key_for(record)
    DOCUMENTS.find { |_, (model, _)| model == record.class.name }&.first
  end

  # The record for a URL key and id, or nil for an unknown key.
  def self.find(key, id)
    model, = DOCUMENTS[key.to_s]
    model&.constantize&.find_by(id: id)
  end

  def self.permission_modules(key)
    DOCUMENTS.dig(key.to_s, 1) || []
  end

  # check_access's own test, over the request's @all_permissions: can_read,
  # not hidden, not blocked, on any one of modules. A module with no
  # permission row is not readable.
  def self.readable?(permissions, modules)
    modules = Array(modules)
    Array(permissions).any? do |perm|
      modules.include?(perm.module) && perm.can_read && !perm.is_hidden && perm.can_accessed
    end
  end

  # "0300-1234567" / "+92 300 1234567" / "923001234567" -> "923001234567".
  # Takes the first number when a field holds several ("0300..., 0321...").
  def self.normalize_phone(raw)
    raw.to_s.split(%r{[,/;]|\bor\b}).each do |part|
      digits = part.gsub(/\D/, '').delete_prefix('00')
      next if digits.length < 7

      return COUNTRY_CODE + digits[1..] if digits.start_with?('0')
      return COUNTRY_CODE + digits if digits.length == 10 && digits.start_with?('3')

      return digits
    end
    nil
  end

  # The first number in a phone field, for tel:/sms: links: "0318 8509885;
  # website, also 0300..." -> "03188509885". Imported leads carry notes in the
  # mobile field, and a raw tel: link handed iOS the whole sentence (it reads
  # ";" and "," as dial pauses). Keeps a "+" before the number; nil when no part has a
  # 7+ digit number.
  def self.dial_phone(raw)
    raw.to_s.split(%r{[,/;]|\bor\b}).each do |part|
      digits = part.gsub(/\D/, '')
      next if digits.length < 7

      return part[/[+\d]/] == '+' ? "+#{digits}" : digits
    end
    nil
  end

  attr_reader :record

  def initialize(record, pos_setting: PosSetting.last)
    @record      = record
    @pos_setting = pos_setting
  end

  # nil without a phone: an unaddressed wa.me link opens WhatsApp's chat picker,
  # and the message is only ever meant for the document's own party.
  def url
    "https://wa.me/#{phone}?text=#{ERB::Util.url_encode(text)}" if phone
  end

  def missing_phone_message
    who = party_name ? "#{party_name} has" : 'This record has'
    "#{who} no mobile number saved, so it cannot be shared on WhatsApp. Add one to their contact details first."
  end

  def phone
    return @phone if defined?(@phone)

    candidates = Array(record.try(:contacts)).flat_map { |c| [c.mobile, c.office, c.home] }
    contact = party.try(:contact)
    candidates += [contact.mobile, contact.office, contact.home] if contact
    @phone = candidates.lazy.filter_map { |raw| self.class.normalize_phone(raw) }.first
  end

  def text
    [header_block, greeting_block, items_block, money_block, note_block, footer_block]
      .compact_blank.join("\n\n")
  end

  # The caption under the PDF for "Send PDF on WhatsApp": the message without
  # the item list, which the PDF itself carries.
  def pdf_caption
    greeting = "Dear #{party_name},\nPlease find your #{label.downcase} attached." if party_name
    [header_block, greeting, money_block, footer_block].compact_blank.join("\n\n")
  end

  # "Sale Invoice 12-345.pdf" — what the party sees in the chat.
  def pdf_file_name
    "#{label} #{number.delete_prefix('#').tr('#', '-')}.pdf".gsub(%r{[/\\:*?"<>|]+}, '-')
  end

  private

  def model
    record.class.name
  end

  def voucher?
    VOUCHERS.include?(model)
  end

  def kind
    record.try(:transaction_type).presence || record.try(:kind).presence
  end

  def sale_side?
    return true if %w[Sale SaleReturn ColdStorageOutward OrderOutward].include?(model)

    voucher? && SALE_KINDS.include?(kind.to_s)
  end

  def label
    case model
    when 'Order', 'SaleOrder', 'PurchaseOrder' then "#{kind.presence || 'Sale'} Order"
    when 'SaleReturn'          then 'Sale Return'
    when 'PurchaseReturn'      then 'Purchase Return'
    when 'Expense'             then 'Expense Bill'
    when 'ExpenseVoucher'      then 'Expense Voucher'
    when 'ExpenseEntry'        then 'Expense Entry'
    when 'ExpenseEntryVoucher' then 'Expense Voucher Entry'
    when 'Payment'             then 'Payment'
    when 'LedgerBook'          then 'Ledger Entry'
    when 'StaffLedgerBook'     then 'Staff Account Entry'
    when 'PurchaseSaleDetail', 'Purchase', 'Sale' then KIND_LABELS.fetch(kind.to_s, 'Invoice')
    else model.titleize
    end
  end

  def number
    if record.has_attribute?(:code) && record.code.present?
      record.code
    elsif record.has_attribute?(:voucher_id) && record.voucher_id.present?
      "#{record.voucher_id}##{record.id}"
    else
      "##{record.id}"
    end
  end

  def date
    (record.try(:transaction_at) || record.created_at)&.strftime('%d %b %Y')
  end

  def business_name
    @pos_setting&.brand_name.presence
  end

  def party
    return @party if defined?(@party)

    @party = record.try(:sys_user) || record.try(:supplier) || record.try(:staff) || paymentable_party
  end

  def paymentable_party
    owner = record.try(:paymentable)
    owner && (owner.try(:sys_user) || owner.try(:supplier) || owner.try(:staff))
  rescue NameError
    # paymentable_type naming a model that no longer exists.
    nil
  end

  def party_name
    party && (party.try(:name).presence || party.try(:full_name).presence)
  end

  def header_block
    lines = []
    lines << "*#{business_name}*" if business_name
    lines << "*#{label}* No. #{number}"
    lines << "Date: #{date}" if date
    lines.join("\n")
  end

  def greeting_block
    return unless party_name

    "Dear #{party_name},\nHere are the details of this #{label.downcase}."
  end

  # ── Items ────────────────────────────────────────────────────────────────

  def items_block
    lines = item_lines
    return if lines.empty?

    shown = lines.first(MAX_ITEMS)
    shown << "…and #{lines.size - MAX_ITEMS} more" if lines.size > MAX_ITEMS
    "*Items*\n#{shown.join("\n")}"
  end

  def item_lines
    case model
    when 'Expense'
      entry_lines(record.expense_entries.includes(:expense_type))
    when 'ExpenseVoucher'
      entry_lines(record.expense_entry_vouchers.where(deleted_at: nil).includes(:expense_type))
    else
      return [] unless voucher?

      line_items.each_with_index.map { |item, i| voucher_item_line(item, i + 1) }
    end
  end

  def line_items
    items = case model
            when 'Order', 'SaleOrder', 'PurchaseOrder' then record.order_items
            when 'PurchaseSaleDetail' then record.purchase_sale_items
            else record.line_items
            end
    items.includes(:product, :item)
  end

  def voucher_item_line(item, index)
    name  = item.product&.title.to_s.strip.presence || item.item&.title.to_s.strip.presence || 'Item'
    qty   = item.quantity.to_f
    unit  = (sale_side? ? item.sale_price : item.cost_price).to_f
    total = (sale_side? ? item.total_sale_price : item.total_cost_price).to_f
    total = unit * qty if total.zero?

    line = "#{index}. #{name}"
    # Cold-storage lines are often unpriced and carry their count elsewhere.
    return line if total.zero? && qty.zero?
    return "#{line} — Qty #{quantity(qty)}" if total.zero?
    return "#{line} — #{money(total)}" if qty.zero? || unit.zero?

    "#{line} — #{quantity(qty)} × #{money(unit)} = #{money(total)}"
  end

  def entry_lines(entries)
    entries.each_with_index.map do |entry, i|
      "#{i + 1}. #{entry.expense_type&.title.presence || 'Expense'} — #{debit_credit(entry)}"
    end
  end

  def debit_credit(entry)
    debit  = (entry.debit || entry.amount).to_f
    credit = entry.credit.to_f
    parts = []
    parts << money(debit) if debit.nonzero?
    parts << "Credit #{money(credit)}" if credit.nonzero?
    parts.presence&.join(', ') || money(0)
  end

  # ── Money ────────────────────────────────────────────────────────────────

  def money_block
    lines = case model
            when 'Expense'
              [["Total expense", record.expense]] + optional_line('Credit', record.credit)
            when 'ExpenseVoucher'
              [["Total expense", record.debit]] + optional_line('Credit', record.credit)
            when 'ExpenseEntry', 'ExpenseEntryVoucher'
              [['Amount', record.debit || record.amount]] + optional_line('Credit', record.credit)
            when 'Payment'
              jama_benam_lines
            when 'LedgerBook', 'StaffLedgerBook'
              jama_benam_lines + optional_line('Balance', record.balance)
            else
              priced_voucher? ? voucher_money_lines : []
            end
    lines = lines.map { |name, value| "#{name}: #{money(value)}" }
    lines << balance_line if priced_voucher?
    lines.join("\n").presence
  end

  # Unpriced documents (most cold-storage receipts) would otherwise read
  # "Total bill: Rs 0 … Fully paid".
  def priced_voucher?
    voucher? && [bill, discount, paid].any?(&:nonzero?)
  end

  def jama_benam_lines
    optional_line('Credit (Jama)', record.credit) + optional_line('Debit (Benam)', record.debit)
  end

  def optional_line(name, value)
    value.to_f.nonzero? ? [[name, value]] : []
  end

  def voucher_money_lines
    [['Total bill', bill]] + optional_line('Discount', discount) + [['Paid', paid]]
  end

  # An order's deliveries are invoices carrying their own discount and payment
  # (OrderHeader#deliveries); the order screens count them, so this does too.
  def deliveries
    @deliveries ||= record.is_a?(OrderHeader) ? record.deliveries : nil
  end

  def bill
    record.total_bill.to_f
  end

  def discount
    @discount ||= record.discount_price.to_f + (deliveries ? deliveries.sum { |d| d.discount_price.to_f } : 0)
  end

  def paid
    @paid ||= record.amount.to_f + (deliveries ? deliveries.sum { |d| d.amount.to_f } : 0)
  end

  def balance_line
    balance = (bill - discount - paid).round(2)
    if balance.positive?
      "*#{sale_side? ? 'Balance due' : 'Balance'}: #{money(balance)}*"
    elsif balance.negative?
      "*Advance / overpaid: #{money(balance.abs)}*"
    else
      '*Fully paid*'
    end
  end

  # ── Closing ──────────────────────────────────────────────────────────────

  # external_comments is the note meant for the party; the plain comment on a
  # voucher is internal. Expense and ledger comments are the entry's own
  # description, so those go out.
  def note_block
    note = voucher? ? record.try(:external_comments) : record.try(:comment)
    "Note: #{note.to_s.strip}" if note.present?
  end

  def footer_block
    lines = []
    lines << 'Thank you for your business.' if voucher? && party_name
    contact = [business_name, @pos_setting&.phone.presence].compact.join(' · ')
    lines << contact if contact.present?
    lines.join("\n")
  end

  def money(value)
    "#{CURRENCY} #{number_to_delimited(value.to_f.round(2).then { |v| v == v.to_i ? v.to_i : v })}"
  end

  def quantity(value)
    value == value.to_i ? value.to_i.to_s : value.round(3).to_s
  end
end
