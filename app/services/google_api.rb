# frozen_string_literal: true

require 'net/http'

# Google sign-in and Google Sheets calls for Lead Automations' sheet step
# (GoogleAccount, LeadFlowSheet).
#
# Server-wide configuration, from the environment (Puma AND Sidekiq):
#   GOOGLE_CLIENT_ID      OAuth client (type "Web application")
#   GOOGLE_CLIENT_SECRET  its secret
#   GOOGLE_API_KEY        optional: browser key for the Google Picker
#   GOOGLE_APP_ID         optional: the Cloud project NUMBER, so a sheet
#                         picked in the Picker is granted to the CRM
# Without the last two, "Choose existing sheet" is hidden and the step only
# offers "Create a new sheet".
module GoogleApi
  class Error < StandardError
    attr_reader :status

    def initialize(message, status: nil)
      super(message)
      @status = status
    end

    # Access was revoked or the refresh token expired: sign in again.
    def auth?
      status.to_i == 401 || message.include?('invalid_grant')
    end
  end

  SCOPES = %w[openid email profile https://www.googleapis.com/auth/drive.file].freeze
  SHEETS = 'https://sheets.googleapis.com/v4/spreadsheets'

  module_function

  def configured?
    client_id.present? && client_secret.present?
  end

  def picker_configured?
    configured? && ENV['GOOGLE_API_KEY'].present? && ENV['GOOGLE_APP_ID'].present?
  end

  def client_id
    ENV['GOOGLE_CLIENT_ID'].presence
  end

  def client_secret
    ENV['GOOGLE_CLIENT_SECRET'].presence
  end

  # --- Sign-in --------------------------------------------------------------

  def oauth_url(redirect_uri:, state:)
    query = {
      client_id: client_id, redirect_uri: redirect_uri, state: state, response_type: 'code',
      scope: SCOPES.join(' '), access_type: 'offline', prompt: 'consent', include_granted_scopes: 'true'
    }
    "https://accounts.google.com/o/oauth2/v2/auth?#{query.to_query}"
  end

  # code → { access_token:, refresh_token:, expires_at:, user: { sub, email, name, picture } }
  def exchange_code(code, redirect_uri:)
    token = form_post('https://oauth2.googleapis.com/token',
                      code: code, client_id: client_id, client_secret: client_secret,
                      redirect_uri: redirect_uri, grant_type: 'authorization_code')
    unless token['scope'].to_s.include?('drive.file')
      raise Error, 'Google did not grant access to Sheets. Sign in again and tick “See, edit, create and delete only the specific Google Drive files you use with this app”.'
    end

    user = request(Net::HTTP::Get, 'https://openidconnect.googleapis.com/v1/userinfo', token['access_token'])
    { access_token: token['access_token'], refresh_token: token['refresh_token'],
      expires_at: token['expires_in'].to_i.seconds.from_now, user: user }
  end

  def refresh(refresh_token)
    raise Error.new('Google access was lost. Sign in with Google again.', status: 401) if refresh_token.blank?

    token = form_post('https://oauth2.googleapis.com/token',
                      refresh_token: refresh_token, client_id: client_id, client_secret: client_secret,
                      grant_type: 'refresh_token')
    { access_token: token['access_token'], expires_at: token['expires_in'].to_i.seconds.from_now }
  end

  # --- Sheets ---------------------------------------------------------------

  def create_spreadsheet(token, title:, tab:)
    request(Net::HTTP::Post, SHEETS, token, {
              properties: { title: title },
              sheets: [{ properties: { title: tab, gridProperties: { frozenRowCount: 1 } } }]
            })
  end

  def spreadsheet(token, id)
    request(Net::HTTP::Get, "#{SHEETS}/#{id}?fields=spreadsheetId,spreadsheetUrl,properties.title,sheets.properties(sheetId,title)", token)
  end

  def add_tab(token, id, tab)
    request(Net::HTTP::Post, "#{SHEETS}/#{id}:batchUpdate", token,
            { requests: [{ addSheet: { properties: { title: tab, gridProperties: { frozenRowCount: 1 } } } }] })
  end

  def values(token, id, range)
    request(Net::HTTP::Get, "#{SHEETS}/#{id}/values/#{ERB::Util.url_encode(range)}", token)['values'] || []
  end

  # RAW: stored exactly as sent, so "+92300…" stays text and keeps its +.
  def write(token, id, range, rows)
    request(Net::HTTP::Put, "#{SHEETS}/#{id}/values/#{ERB::Util.url_encode(range)}?valueInputOption=RAW", token,
            { range: range, values: rows })
  end

  def append(token, id, range, rows)
    request(Net::HTTP::Post, "#{SHEETS}/#{id}/values/#{ERB::Util.url_encode(range)}:append?valueInputOption=RAW&insertDataOption=INSERT_ROWS",
            token, { values: rows })
  end

  def bold_header(token, id, sheet_id)
    request(Net::HTTP::Post, "#{SHEETS}/#{id}:batchUpdate", token, {
              requests: [{ repeatCell: {
                range: { sheetId: sheet_id, startRowIndex: 0, endRowIndex: 1 },
                cell: { userEnteredFormat: { textFormat: { bold: true } } },
                fields: 'userEnteredFormat.textFormat.bold'
              } }]
            })
  end

  # --- HTTP -----------------------------------------------------------------

  def form_post(url, params)
    uri = URI(url)
    req = Net::HTTP::Post.new(uri)
    req.set_form_data(params)
    fetch(uri, req)
  end

  def request(klass, url, token, body = nil)
    uri = URI(url)
    req = klass.new(uri)
    req['Authorization'] = "Bearer #{token}"
    if body
      req['Content-Type'] = 'application/json'
      req.body = body.to_json
    end
    fetch(uri, req)
  end

  def fetch(uri, req)
    res = Net::HTTP.start(uri.host, uri.port, use_ssl: true, open_timeout: 8, read_timeout: 30) { |h| h.request(req) }
    body = JSON.parse(res.body.presence || '{}')
    unless res.is_a?(Net::HTTPSuccess)
      err = body['error']
      message = err.is_a?(Hash) ? err['message'] : [err, body['error_description']].compact.join(': ')
      raise Error.new(friendly(message.presence || "Google answered HTTP #{res.code}", res.code), status: res.code)
    end
    body
  rescue JSON::ParserError
    raise Error.new("Google answered HTTP #{res&.code}", status: res&.code)
  rescue Net::OpenTimeout, Net::ReadTimeout, SocketError, Errno::ECONNREFUSED, Errno::ECONNRESET, OpenSSL::SSL::SSLError => e
    raise Error, "Could not reach Google (#{e.class.name.demodulize})"
  end

  def friendly(message, code)
    case code.to_i
    when 404 then 'That Google Sheet was not found. It may have been deleted. Choose or create another.'
    when 403 then "The CRM has no access to that Google Sheet (#{message}). Create a new sheet or pick it again."
    else message
    end
  end
end
