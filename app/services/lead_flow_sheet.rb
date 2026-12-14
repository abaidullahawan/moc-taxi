# frozen_string_literal: true

# The optional fourth step of a LeadFlow: add each lead as a row in a Google
# Sheet the admin connected with "Sign in with Google" (GoogleAccount) and
# then created or picked in the builder.
#
#   LeadFlowRunner (lead saved) ──▶ LeadFlowSheetJob ──Sheets API──▶ row
#
# Columns follow the sheet's header row: a column the sheet doesn't have yet
# (a new form question) is added at the end. Rows are keyed on "Facebook
# lead ID", so a resend updates the lead's row instead of adding another.
# Values are written RAW, so phone numbers keep their + and leading zeros.
#
# Flow settings: sheet_enabled, google_account_id, spreadsheet_id,
# spreadsheet_name, spreadsheet_url, sheet_tab. Delivery status lives in
# LeadFlowRun#meta['sheet'].
module LeadFlowSheet
  DEFAULT_TAB = 'Facebook Leads'
  KEY = 'Facebook lead ID'

  module_function

  def enabled?(flow)
    s = flow.settings
    s['sheet_enabled'] && s['google_account_id'].present? && s['spreadsheet_id'].present?
  end

  def account(flow)
    GoogleAccount.for_company(flow.company).find_by(id: flow.settings['google_account_id'])
  end

  def tab(flow)
    flow.settings['sheet_tab'].presence || DEFAULT_TAB
  end

  # The row for a finished run: [[header, value], ...] in column order.
  def row_for(flow, run)
    answers = Array(run.answers)
    by_field = ->(field) { answers.find { |a| a['field'] == field }&.dig('value') }
    meta = run.meta || {}
    [
      ['Received', run.created_at&.in_time_zone&.strftime('%Y-%m-%d %H:%M')],
      ['Submitted', run.lead_created_at&.in_time_zone&.strftime('%Y-%m-%d %H:%M')],
      ['Name', run.lead_name.presence || by_field.call('name')],
      ['Phone', by_field.call('phone')],
      ['Email', by_field.call('email')]
    ] + answers.map { |a| [a['label'].presence || a['key'], a['value']] } + [
      ['Campaign', meta['campaign_name']],
      ['Ad set', meta['adset_name']],
      ['Ad', meta['ad_name']],
      ['Form', flow.form_name],
      ['Platform', meta['platform']],
      ['CRM status', run.status.to_s.capitalize],
      ['CRM lead ID', run.lead_id],
      ['Automation', flow.name],
      [KEY, run.leadgen_id]
    ]
  end

  def sample_row(flow)
    questions = flow.questions.presence || [{ 'key' => 'full_name', 'label' => 'Full name' }]
    [
      ['Received', Time.current.strftime('%Y-%m-%d %H:%M')],
      ['Name', 'Test lead (from the CRM)'], ['Phone', '+920000000000'], ['Email', 'test@example.com']
    ] + questions.map { |q| [q['label'].presence || q['key'], 'Sample answer'] } + [
      ['Campaign', 'Test'], ['Form', flow.form_name], ['CRM status', 'Test'],
      ['Automation', flow.name], [KEY, "TEST-#{flow.id}"]
    ]
  end

  # Creates a spreadsheet in the account's Drive. Returns settings to store.
  def create(account, title:, tab:)
    sheet = GoogleApi.create_spreadsheet(account.access_token!, title: title, tab: tab)
    { 'spreadsheet_id' => sheet['spreadsheetId'], 'spreadsheet_name' => sheet.dig('properties', 'title'),
      'spreadsheet_url' => sheet['spreadsheetUrl'], 'sheet_tab' => tab }
  end

  # A spreadsheet the user picked in the Google Picker. Returns settings.
  def adopt(account, spreadsheet_id)
    sheet = GoogleApi.spreadsheet(account.access_token!, spreadsheet_id)
    { 'spreadsheet_id' => sheet['spreadsheetId'], 'spreadsheet_name' => sheet.dig('properties', 'title'),
      'spreadsheet_url' => sheet['spreadsheetUrl'],
      'sheet_tabs' => Array(sheet['sheets']).map { |s| s.dig('properties', 'title') } }
  end

  # Writes one row. Returns the sheet row number. Raises GoogleApi::Error.
  def deliver(flow, row)
    account = account(flow) or raise GoogleApi::Error.new('Sign in with Google in the sheet step first.', status: 401)
    token = account.access_token!
    id = flow.settings['spreadsheet_id'].presence or raise GoogleApi::Error, 'Choose or create a Google Sheet first.'
    name = tab(flow)
    quoted = "'#{name.gsub("'", "''")}'"

    info = GoogleApi.spreadsheet(token, id)
    tab_props = Array(info['sheets']).map { |s| s['properties'] }.find { |p| p['title'] == name }
    tab_props ||= GoogleApi.add_tab(token, id, name).dig('replies', 0, 'addSheet', 'properties')

    headers = Array(GoogleApi.values(token, id, "#{quoted}!1:1").first).map(&:to_s)
    fresh = headers.empty?
    added = row.map { |h, _| h.to_s }.reject { |h| headers.include?(h) }
    if added.any?
      headers += added
      GoogleApi.write(token, id, "#{quoted}!A1", [headers])
      GoogleApi.bold_header(token, id, tab_props['sheetId']) if fresh && tab_props
    end

    values = headers.map { |h| (row.find { |k, _| k.to_s == h }&.last).to_s }
    key_col = headers.index(KEY)
    key = key_col && values[key_col]
    if key.present?
      letter = column_letter(key_col)
      keys = GoogleApi.values(token, id, "#{quoted}!#{letter}2:#{letter}")
      found = keys.index { |r| r.first.to_s == key }
      if found
        line = found + 2
        GoogleApi.write(token, id, "#{quoted}!A#{line}", [values])
        return line
      end
    end

    res = GoogleApi.append(token, id, "#{quoted}!A1", [values])
    res.dig('updates', 'updatedRange').to_s[/(\d+)(?::|\z)/, 1].to_i
  end

  # 0 → A, 25 → Z, 26 → AA
  def column_letter(index)
    letters = +''
    n = index + 1
    while n.positive?
      n, r = (n - 1).divmod(26)
      letters.prepend((65 + r).chr)
    end
    letters
  end
end
