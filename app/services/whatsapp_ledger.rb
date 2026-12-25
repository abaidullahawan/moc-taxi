# frozen_string_literal: true

# "Send ledger on WhatsApp" on the users and staffs lists: a party's ledger
# for a date range, as the PDF the ledger page's own export produces, sent
# from the company's linked number. Rides the same pipeline as "Send PDF on
# WhatsApp" (WhatsappDelivery): WhatsappSharesController#deliver_ledger fixes
# the number and caption, the page fetches #pdf_params on the ledger list with
# ?whatsapp_delivery=, and Sidekiq renders and sends it.
#
# Kept apart from WhatsappShare::DOCUMENTS on purpose: listing SysUser there
# would add "Share on WhatsApp" and "Send PDF on WhatsApp" to every user row,
# and the PDF those would send is the user record, not the ledger.
#
# Also answers which of a page's parties are on WhatsApp (.on_whatsapp), for
# the badge on their photo.
class WhatsappLedger
  include ActiveSupport::NumberHelper

  # URL key => the party model, the ledger it owns, and where it is read.
  #   list:   permission module of the list the row is on (the badge)
  #   ledger: permission module and table of the ledger (the send)
  PARTIES = {
    'sys_user' => { model: 'SysUser', list: 'sys_users', ledger: 'ledger_books',
                    entries: :ledger_books, filter: 'sys_user_id_eq', label: 'Ledger Statement' },
    'staff'    => { model: 'Staff', list: 'staffs', ledger: 'staff_ledger_books',
                    entries: :staff_ledger_books, filter: 'staff_id_eq', label: 'Staff Account Statement' }
  }.freeze

  # A number is looked up again after this long. A "no" expires sooner: the
  # party may sign up to WhatsApp, and a missing badge is the costlier mistake.
  ON_WHATSAPP_FOR     = 7.days
  NOT_ON_WHATSAPP_FOR = 1.day

  def self.key_for(record)
    PARTIES.find { |_, party| party[:model] == record.class.name }&.first
  end

  def self.find(key, id)
    party = PARTIES[key.to_s]
    party && party[:model].constantize.find_by(id: id)
  end

  # { phone => true/false } for the numbers, from the cache where it has an
  # answer and one batched gateway request for the rest. A number the gateway
  # gave no answer for is left out, and not cached.
  def self.on_whatsapp(api, phones)
    phones = phones.compact.uniq
    key = ->(phone) { "whatsapp:on_whatsapp:#{api.instance}:#{phone}" }

    known = phones.each_with_object({}) do |phone, found|
      cached = WhatsappCache.store.read(key.call(phone))
      found[phone] = cached unless cached.nil?
    end

    missing = phones - known.keys
    missing.each_slice(50) do |batch|
      api.whatsapp_numbers(batch).each do |phone, exists|
        WhatsappCache.store.write(key.call(phone), exists, expires_in: exists ? ON_WHATSAPP_FOR : NOT_ON_WHATSAPP_FOR)
        known[phone] = exists
      end
    end
    known
  end

  attr_reader :record, :from, :to

  # from / to: Dates, or nil for an open end.
  def initialize(record, from: nil, to: nil, pos_setting: PosSetting.last)
    @record      = record
    @from        = from
    @to          = to
    @pos_setting = pos_setting
  end

  def key
    self.class.key_for(record)
  end

  def party
    PARTIES.fetch(key)
  end

  # Contact first, then the staff record's own phone field. Same normalising
  # as every other WhatsApp send (WhatsappShare.normalize_phone).
  def phone
    return @phone if defined?(@phone)

    contact = record.try(:contact)
    candidates = contact ? [contact.mobile, contact.office, contact.home] : []
    candidates << record.try(:phone)
    @phone = candidates.lazy.filter_map { |raw| WhatsappShare.normalize_phone(raw) }.first
  end

  def missing_phone_message
    "#{name} has no mobile number saved, so the ledger cannot be sent on WhatsApp. " \
      'Add one to their contact details first.'
  end

  def name
    record.try(:name).to_s.strip.presence || "##{record.id}"
  end

  # The ledger entries the PDF lists: the ledger page's own scope (it leaves
  # out the max_credit / max_debit limit rows) over the range.
  def entries
    scope = record.public_send(party[:entries]).where(max_credit: nil, max_debit: nil)
    scope = scope.where('created_at >= ?', from.beginning_of_day) if from
    scope = scope.where('created_at <= ?', to.end_of_day) if to
    scope
  end

  # The ledger list's query string for this party and range, oldest entry
  # first, as its export PDF reads it (V2::Zerobase::LedgerBooksController
  # #set_filters). pdf: 'index' is what the list's own "Download report" sends.
  def pdf_params
    q = { party[:filter] => record.id, s: ['created_at asc', 'id asc'] }
    q[:created_at_gteq] = from.iso8601 if from
    q[:created_at_lteq] = to.iso8601 if to
    { pdf: 'index', q: q }
  end

  def caption
    totals = entries.pick(Arel.sql('COUNT(*)'), Arel.sql('COALESCE(SUM(debit), 0)'), Arel.sql('COALESCE(SUM(credit), 0)'))
    count, debit, credit = totals
    closing = entries.reorder(created_at: :desc, id: :desc).pick(:balance)

    lines = []
    lines << "*#{business_name}*" if business_name
    lines << "*#{party[:label]}*"
    lines << "Period: #{period}"
    header = lines.join("\n")

    figures = ["Entries: #{count}"]
    figures << "Debit (Benam): #{money(debit)}" if debit.to_f.nonzero?
    figures << "Credit (Jama): #{money(credit)}" if credit.to_f.nonzero?
    figures << "*Closing balance: #{closing_balance(closing)}*" unless closing.nil?

    greeting = "Dear #{name},\nPlease find your account statement attached."
    contact = [business_name, @pos_setting&.phone.presence].compact.join(' · ')
    [header, greeting, figures.join("\n"), contact].compact_blank.join("\n\n")
  end

  # "Ledger Statement Habib Gul Kakar 01Jan26-13Oct26.pdf"
  def pdf_file_name
    span = [from, to].map { |d| d&.strftime('%d%b%y') }
    span = span.all? ? span.join('-') : (span.compact.first ? "#{from ? 'from' : 'to'} #{span.compact.first}" : 'all')
    "#{party[:label]} #{name} #{span}.pdf".gsub(%r{[/\\:*?"<>|]+}, '-').squeeze(' ')
  end

  def period
    if from && to then "#{from.strftime('%d %b %Y')} to #{to.strftime('%d %b %Y')}"
    elsif from    then "from #{from.strftime('%d %b %Y')}"
    elsif to      then "up to #{to.strftime('%d %b %Y')}"
    else 'all entries'
    end
  end

  private

  def business_name
    @pos_setting&.brand_name.presence
  end

  # The PDF's own wording for the sign (pdf_templates ledger_books/index).
  def closing_balance(value)
    value = value.to_f
    return money(0) if value.zero?

    "#{money(value.abs)} #{value.positive? ? 'Jama' : 'Benam'}"
  end

  def money(value)
    "#{WhatsappShare::CURRENCY} #{number_to_delimited(value.to_f.round(2).then { |v| v == v.to_i ? v.to_i : v })}"
  end
end
