# frozen_string_literal: true

require 'json'

# Phones: products tracked by IMEI (Product#imei?).
#
# Such a product keeps one identifier per unit in the usual serial places
# (product_warranties.serial, serial_numbers.title), and that identifier is the
# phone's IMEI 1. Stock, returns, warranties and the stock-take need nothing
# new. A phone's other numbers are optional and ride along (UNIT_FIELDS):
#
#   imei_2         a dual-SIM phone's second IMEI
#   device_serial  the maker's serial number (box, settings, "About phone")
#   eid            the eSIM's 32-digit EID
#
# On the purchase they are in product_warranties.unit_details, and on every
# serial row of the phone in the column of the same name (WarrantySerials).
# Any of them, scanned on a sale, a return, a transfer or a stock-take, is
# swapped for the phone's IMEI 1 (aliases / resolve_text), so it is the same
# unit everywhere.
#
#   Imei.valid?(s) / problem(s)          15 digits with a correct check digit
#   Imei.eid_valid?(s) / eid_problem(s)  32 digits, ISO 7064 MOD 97-10
#   Imei.field_problem(field, s)         either of those, or the serial's shape
#   Imei.details(text)                   { IMEI1 => { field => value } } from
#                                        a unit_details value
#   Imei.details_text(map)               and back
#   Imei.aliases(list, product_id)       { OTHER NUMBER => IMEI1 }
#   Imei.resolve_text(text, product_id)  a box with those swapped in
module Imei
  LENGTH = 15
  EID_LENGTH = 32

  # The optional numbers of a phone, column => label, in the order the
  # purchase form asks for them.
  UNIT_FIELDS = { 'imei_2' => 'IMEI 2', 'device_serial' => 'Serial no.', 'eid' => 'EID' }.freeze

  # A maker's serial: letters, digits and dashes. Apple's are 10-12
  # characters, Samsung's 11, others up to about 20.
  DEVICE_SERIAL = /\A[A-Z0-9][A-Z0-9-]{3,39}\z/

  module_function

  # 15 digits and a valid Luhn check digit, the 15th. Catches a mistyped digit
  # and most swapped pairs, as well as a scan of the box's serial or EAN
  # barcode instead of its IMEI.
  def valid?(value)
    digits = value.to_s.strip
    return false unless digits.match?(/\A\d{#{LENGTH}}\z/o)

    sum = digits.chars.reverse.each_with_index.sum do |ch, i|
      d = ch.to_i
      next d if i.even?

      d *= 2
      d > 9 ? d - 9 : d
    end
    (sum % 10).zero?
  end

  # Why +value+ is not an IMEI, for a message; nil when it is one.
  def problem(value)
    s = value.to_s.strip
    return if valid?(s)
    return "#{s} is not 15 digits" unless s.match?(/\A\d{#{LENGTH}}\z/o)

    "#{s} fails the IMEI check digit — check it was typed or scanned right"
  end

  # An EID: 32 digits whose last two are ISO 7064 MOD 97-10 check digits, so
  # the whole number leaves 1 when divided by 97 (GSMA SGP.29).
  def eid_valid?(value)
    digits = value.to_s.strip
    digits.match?(/\A\d{#{EID_LENGTH}}\z/o) && digits.to_i % 97 == 1
  end

  def eid_problem(value)
    s = value.to_s.strip
    return if eid_valid?(s)
    return "#{s} is not 32 digits" unless s.match?(/\A\d{#{EID_LENGTH}}\z/o)

    "#{s} fails the EID check digits — check it was typed or scanned right"
  end

  # Why +value+ cannot be this phone number +field+ (a UNIT_FIELDS key), nil
  # when it can.
  def field_problem(field, value)
    s = value.to_s.strip.upcase
    case field.to_s
    when 'imei_2' then problem(s)
    when 'eid' then eid_problem(s)
    when 'device_serial'
      "#{s} is not a serial number (4-40 letters, digits or dashes)" unless s.match?(DEVICE_SERIAL)
    end
  end

  # A unit_details value as { IMEI1 => { field => VALUE } }: upcased and
  # stripped, blanks and unknown fields dropped, a phone with nothing left
  # dropped. The value is JSON; a line-per-phone "IMEI1 IMEI2" text (the
  # first shape of this field) is read as IMEI 2s.
  def details(text)
    text = text.to_s.strip
    return {} if text.empty?

    raw = begin
      JSON.parse(text)
    rescue JSON::ParserError
      text.split(/\r?\n/).each_with_object({}) do |line, out|
        first, second = line.strip.split(/[\s,\/]+/, 2)
        out[first] = { 'imei_2' => second } if first.present?
      end
    end
    return {} unless raw.is_a?(Hash)

    raw.each_with_object({}) do |(first, fields), out|
      first = first.to_s.strip.upcase
      next if first.empty? || !fields.is_a?(Hash)

      kept = fields.each_with_object({}) do |(field, value), h|
        value = value.to_s.strip.upcase
        h[field.to_s] = value if UNIT_FIELDS.key?(field.to_s) && value.present?
      end
      out[first] = kept if kept.any?
    end
  end

  # +map+ back to the stored JSON, nil when no phone has a number.
  def details_text(map)
    map = details(map.to_json)
    map.empty? ? nil : map.to_json
  end

  # The UNIT_FIELDS columns this tenant's +model+ table has (migrations run
  # per tenant).
  def columns(model = SerialNumber)
    have = model.connection.schema_cache.columns_hash(model.table_name)
    UNIT_FIELDS.keys.select { |c| have.key?(c) }
  rescue ActiveRecord::StatementInvalid
    []
  end

  # Rows of +scope+ where any of the phone-number +cols+ is one of +values+.
  def any_number(scope, values, cols)
    cols.map { |c| scope.where(c => values) }.reduce(:or)
  end

  # { NUMBER => IMEI1 } for those of +list+ that are another number (IMEI 2,
  # serial, EID) of a unit of +product_id+, so a phone entered by any of them
  # on a sale, a return or a transfer resolves to its identifier. Empty when
  # the product is not tracked by IMEI or the tenant has none of the columns.
  def aliases(list, product_id)
    list = Array(list).map { |s| s.to_s.strip.upcase }.reject(&:blank?).uniq
    cols = columns
    return {} if list.empty? || product_id.blank? || cols.empty?
    return {} unless Product.unscoped.where(id: product_id).pick(:serial_kind) == 'imei'

    # An entry that is already a unit's IMEI 1 stays as typed.
    known = SerialNumber.where(product_id: product_id, title: list).distinct.pluck(:title).map(&:upcase)
    wanted = (list - known).to_set
    return {} if wanted.empty?

    any_number(SerialNumber.where(product_id: product_id), wanted.to_a, cols)
      .order(voucher_date: :desc, id: :desc)
      .pluck(:title, *cols)
      .each_with_object({}) do |(first, *numbers), out|
        numbers.each do |n|
          n = n.to_s.upcase
          out[n] ||= first if wanted.include?(n)
        end
      end
  end

  # +text+ (one per line) with every other number of a +product_id+ phone
  # swapped for its IMEI 1, in place, in order. Returns [text, aliases_used].
  def resolve_text(text, product_id)
    lines = text.to_s.split(/\r?\n/)
    found = aliases(lines, product_id)
    return [text, {}] if found.empty?

    swapped = lines.map { |line| found.fetch(line.strip.upcase, line) }
    [swapped.join("\n"), found]
  end
end
