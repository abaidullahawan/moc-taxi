# frozen_string_literal: true

require 'csv'
require 'json'

# Turns an uploaded leads file of any common format into a CSV::Table, the
# shape LeadCsv.import reads.
#
#   CSV / TSV / TXT   any delimiter (, ; tab |), UTF-8 / UTF-16 / Latin-1
#   XLSX / XLSM       first sheet (roo)
#   XLS               Excel 97-2003 (roo-xls); "xls" files that are really an
#                     HTML table or tab-separated text are read as such
#   ODS               OpenOffice / LibreOffice (roo)
#   HTML              first <table>
#   JSON              an array of objects, or { "leads" | "data": [...] }
#   VCF               vCard contacts (phone address books)
#
# The format is chosen by the file's content first and its extension second,
# because people rename files and some apps export HTML or text as ".xls".
# Raises Unreadable with a message fit to show the user.
class LeadImportFile
  class Unreadable < StandardError; end

  EXTENSIONS = %w[.csv .tsv .txt .xlsx .xlsm .xls .ods .json .vcf .htm .html].freeze
  ACCEPT = (EXTENSIONS + %w[
    text/csv text/plain text/tab-separated-values text/vcard text/x-vcard application/json
    application/vnd.ms-excel
    application/vnd.openxmlformats-officedocument.spreadsheetml.sheet
    application/vnd.oasis.opendocument.spreadsheet
  ]).join(',').freeze

  ZIP_MAGIC = "PK\x03\x04".b
  OLE_MAGIC = "\xD0\xCF\x11\xE0\xA1\xB1\x1A\xE1".b
  DELIMITERS = [',', ';', "\t", '|'].freeze

  def self.read(upload)
    new(upload).table
  end

  def initialize(upload)
    raise Unreadable, 'Choose a file to import.' if upload.blank?

    @path = upload.respond_to?(:path) ? upload.path : upload.to_s
    @name = (upload.respond_to?(:original_filename) && upload.original_filename).presence || @path
    @ext = File.extname(@name.to_s).downcase
    @raw = File.binread(@path)
    raise Unreadable, 'The file is empty.' if @raw.empty?
  end

  def table
    rows = extract_rows
    rows = rows.map { |row| row.map { |cell| clean(cell) } }
               .reject { |row| row.all?(&:blank?) }
    rows = drop_title_rows(rows)
    raise Unreadable, 'The file has no rows to import.' if rows.size < 2

    headers = rows.first.map(&:to_s)
    CSV::Table.new(rows.drop(1).map { |row| CSV::Row.new(headers, row.first(headers.size)) },
                   headers: headers)
  end

  private

  # Sheets often open with a title ("Lahore Restaurants - Nov 2026") in A1 and
  # the headers below it. Leading rows with a single filled cell are skipped
  # when the sheet has more columns than that.
  def drop_title_rows(rows)
    width = rows.first(20).map { |row| row.count(&:present?) }.max.to_i
    return rows if width < 2

    rows.drop_while { |row| row.count(&:present?) < 2 }
  end

  def extract_rows
    if @raw.start_with?(ZIP_MAGIC)
      if zip_entry?('xl/workbook.xml') then spreadsheet_rows(Roo::Excelx)
      elsif zip_entry?('content.xml') then spreadsheet_rows(Roo::OpenOffice)
      else unsupported!
      end
    elsif @raw.start_with?(OLE_MAGIC)
      spreadsheet_rows(Roo::Excel)
    elsif @raw.start_with?('%PDF'.b) || @raw.byteslice(0, 4096).count("\u0000".b) > 8 && !utf16?
      unsupported!
    else
      text_rows(decode(@raw))
    end
  end

  def unsupported!
    raise Unreadable, "#{File.extname(@name.to_s).delete('.').upcase.presence || 'This'} files can't be imported. " \
                      'Use Excel (.xlsx, .xls), CSV, OpenOffice (.ods), JSON or contacts (.vcf).'
  end

  def utf16?
    @raw.start_with?("\xFF\xFE".b, "\xFE\xFF".b)
  end

  # --- spreadsheets ----------------------------------------------------------

  def spreadsheet_rows(klass)
    book = klass.new(@path, file_warning: :ignore)
    sheet = book.sheet(book.sheets.first)
    return [] if sheet.first_row.nil?

    (sheet.first_row..sheet.last_row).map do |r|
      (1..sheet.last_column).map { |c| spreadsheet_cell(sheet, r, c) }
    end
  rescue Unreadable
    raise
  rescue StandardError => e
    Rails.logger.warn("LeadImportFile #{klass}: #{e.class} #{e.message}")
    raise Unreadable, 'The spreadsheet could not be opened. It may be password-protected or damaged - ' \
                      'open it and save a fresh copy, or save it as CSV.'
  end

  # Whole numbers come back as floats (3001234567.0). A number cell formatted
  # with a fixed width (e.g. "00000000000" to keep a phone's leading 0) gives
  # its displayed text instead, where roo exposes it.
  def spreadsheet_cell(sheet, row, col)
    value = sheet.cell(row, col)
    case value
    when Float, Integer, BigDecimal
      displayed = displayed_number(sheet, row, col)
      return displayed if displayed

      value.to_f == value.to_i ? value.to_i.to_s : value.to_s
    when DateTime, Time then value.strftime('%Y-%m-%d %H:%M')
    when Date then value.strftime('%Y-%m-%d')
    else value
    end
  end

  def displayed_number(sheet, row, col)
    return unless sheet.respond_to?(:excelx_format)

    format = sheet.excelx_format(row, col).to_s
    return unless format.match?(/\A0+\z/)

    sheet.cell(row, col).to_i.to_s.rjust(format.length, '0')
  rescue StandardError
    nil
  end

  def zip_entry?(name)
    require 'zip'
    Zip::File.open(@path) { |zip| zip.find_entry(name).present? }
  rescue StandardError
    false
  end

  # --- text formats ----------------------------------------------------------

  def text_rows(text)
    stripped = text.lstrip
    return vcard_rows(text) if stripped.match?(/\ABEGIN:VCARD/i)
    return json_rows(stripped) if stripped.start_with?('[', '{')
    return html_rows(text) if stripped.match?(/\A(<!doctype html|<html|<table|<\?xml|<meta)/i)

    if %w[.xlsx .xlsm .xls .ods].include?(@ext) && text.include?("\u0000")
      raise Unreadable, 'The spreadsheet could not be opened. Save it again from Excel, or save it as CSV.'
    end

    delimited_rows(text)
  end

  def delimited_rows(text)
    header = text.each_line.find { |line| line.strip.present? }.to_s
    sep = DELIMITERS.max_by { |d| header.count(d) }
    sep = ',' if header.count(sep).zero?
    CSV.parse(text, col_sep: sep, liberal_parsing: true)
  rescue CSV::MalformedCSVError => e
    raise Unreadable, "The file could not be read (#{e.message}). Check it opens in Excel, or export a sample to compare."
  end

  def json_rows(text)
    data = JSON.parse(text)
    data = data['leads'] || data['data'] || data['records'] || [data] if data.is_a?(Hash)
    records = Array(data).select { |r| r.is_a?(Hash) }
    raise Unreadable, 'The JSON file has no lead objects. Use a list like [{"name": "...", "phone": "..."}].' if records.empty?

    headers = records.flat_map(&:keys).map(&:to_s).uniq
    [headers] + records.map { |r| headers.map { |h| r[h].is_a?(Enumerable) ? r[h].to_json : r[h] } }
  rescue JSON::ParserError
    raise Unreadable, 'The JSON file could not be read - it is not valid JSON.'
  end

  def html_rows(text)
    table = Nokogiri::HTML(text).at_css('table')
    raise Unreadable, 'No table was found in the file.' if table.nil?

    table.css('tr').map { |tr| tr.css('th,td').map { |cell| cell.text.squish } }
  end

  VCARD_FIELDS = { 'FN' => 'name', 'TEL' => 'phone', 'EMAIL' => 'email', 'ADR' => 'address',
                   'ORG' => 'company', 'TITLE' => 'occupation', 'NOTE' => 'notes' }.freeze

  # One row per BEGIN:VCARD..END:VCARD. A card's 2nd and later phones go to
  # office_phone / home_phone by their TYPE, else to extra phone columns.
  def vcard_rows(text)
    unfolded = text.gsub(/\r?\n[ \t]/, '')
    cards = unfolded.scan(/BEGIN:VCARD(.*?)END:VCARD/mi).map do |(body)|
      card = {}
      body.each_line do |line|
        key, value = line.strip.split(':', 2)
        next if value.blank? || key.blank?

        prop, *params = key.split(';')
        prop = prop.sub(/\Aitem\d+\./i, '').upcase
        value = vcard_value(prop, value)
        if prop == 'N' && card['name'].blank?
          last, first = value.split(';')
          card['name'] = [first, last].compact_blank.join(' ').presence
        elsif prop == 'TEL'
          add_vcard_phone(card, value, params.join(';'))
        elsif (field = VCARD_FIELDS[prop]) && card[field].blank?
          card[field] = value
        end
      end
      card.compact_blank
    end
    raise Unreadable, 'No contacts were found in the vCard file.' if cards.empty?

    headers = cards.flat_map(&:keys).uniq
    [headers] + cards.map { |card| headers.map { |h| card[h] } }
  end

  def vcard_value(prop, value)
    value = value.gsub('\\n', ' ').gsub(/\\([,;\\])/, '\1')
    prop == 'ADR' ? value.split(';').compact_blank.join(', ') : value.strip
  end

  def add_vcard_phone(card, value, params)
    value = value.sub(/\Atel:/i, '').strip
    slot = if card['phone'].blank? then 'phone'
           elsif params.match?(/work/i) && card['office_phone'].blank? then 'office_phone'
           elsif params.match?(/home/i) && card['home_phone'].blank? then 'home_phone'
           else
             (2..).lazy.map { |n| "phone_#{n}" }.find { |k| card[k].blank? }
           end
    card[slot] = value
  end

  # --- encoding --------------------------------------------------------------

  # UTF-8 (with or without BOM) and UTF-16 (Excel's "Unicode Text") are kept as
  # they are; anything else is read as Windows-1252, which Latin-1 CSVs from
  # older Excel versions are.
  def decode(bytes)
    if bytes.start_with?("\xEF\xBB\xBF".b)
      bytes.byteslice(3..).force_encoding('UTF-8')
    elsif bytes.start_with?("\xFF\xFE".b)
      bytes.byteslice(2..).force_encoding('UTF-16LE').encode('UTF-8', invalid: :replace, undef: :replace)
    elsif bytes.start_with?("\xFE\xFF".b)
      bytes.byteslice(2..).force_encoding('UTF-16BE').encode('UTF-8', invalid: :replace, undef: :replace)
    elsif (utf8 = bytes.dup.force_encoding('UTF-8')).valid_encoding?
      utf8
    else
      bytes.force_encoding('Windows-1252').encode('UTF-8', invalid: :replace, undef: :replace)
    end
  end

  def clean(cell)
    return nil if cell.nil?

    cell.to_s.encode('UTF-8', invalid: :replace, undef: :replace).delete("\u0000").strip.presence
  end
end
