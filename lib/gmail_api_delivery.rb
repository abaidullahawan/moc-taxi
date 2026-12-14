require 'net/http'
require 'json'
require 'base64'

# ActionMailer delivery method that sends through the Gmail API over HTTPS
# instead of SMTP.
#
# Why: the production host's provider blocks outbound SMTP -- connections to
# smtp.gmail.com on 587 and 465 time out (Net::OpenTimeout) while port 443 is
# open. The API sends as the same Gmail account (munchionclick@gmail.com), so
# From, DKIM and the Sent folder are exactly what SMTP produced.
#
# Auth is OAuth2 with a long-lived refresh token for that account, scope
# https://www.googleapis.com/auth/gmail.send. Access tokens last an hour and
# are cached per process. Registered and switched on in
# config/initializers/gmail_api_delivery.rb.
class GmailApiDelivery
  TOKEN_URL = URI('https://oauth2.googleapis.com/token')
  SEND_URL  = URI('https://gmail.googleapis.com/gmail/v1/users/me/messages/send')

  class Error < StandardError; end

  @token = nil
  @token_expires_at = Time.at(0)
  @token_lock = Mutex.new

  class << self
    attr_accessor :token, :token_expires_at, :token_lock
  end

  attr_accessor :settings

  def initialize(settings)
    @settings = settings
  end

  def deliver!(mail)
    # Mail drops Bcc from the encoded message by default (SMTP carries it in
    # the envelope instead). The API reads recipients from the headers and
    # strips Bcc itself before delivery, so it has to be included here or BCC
    # recipients silently get nothing.
    mail[:bcc].include_in_headers = true if mail[:bcc]

    response = post(SEND_URL, { raw: Base64.urlsafe_encode64(mail.encoded) }.to_json,
                     'Authorization' => "Bearer #{access_token}", 'Content-Type' => 'application/json')
    return response if response.is_a?(Net::HTTPSuccess)

    # A revoked or expired token: drop the cached one so a retry fetches fresh.
    self.class.token = nil if response.code == '401'
    raise Error, "Gmail API send failed (HTTP #{response.code}): #{error_message(response)}"
  end

  private

  def access_token
    self.class.token_lock.synchronize do
      if self.class.token.nil? || Time.current >= self.class.token_expires_at
        response = post(TOKEN_URL, URI.encode_www_form(
          client_id: settings[:client_id],
          client_secret: settings[:client_secret],
          refresh_token: settings[:refresh_token],
          grant_type: 'refresh_token'
        ), 'Content-Type' => 'application/x-www-form-urlencoded')
        unless response.is_a?(Net::HTTPSuccess)
          raise Error, "Gmail API token refresh failed (HTTP #{response.code}): #{error_message(response)}"
        end

        body = JSON.parse(response.body)
        self.class.token = body.fetch('access_token')
        # A minute early, so a token never expires mid-request.
        self.class.token_expires_at = Time.current + body.fetch('expires_in', 3600).to_i - 60
      end
      self.class.token
    end
  end

  def post(uri, body, headers)
    Net::HTTP.start(uri.host, uri.port, use_ssl: true, open_timeout: 10, read_timeout: 30) do |http|
      http.post(uri.request_uri, body, headers)
    end
  end

  def error_message(response)
    # Send errors are {"error": {"message": ...}}; token errors are
    # {"error": "invalid_grant", "error_description": ...}.
    parsed = JSON.parse(response.body.to_s)
    error = parsed['error']
    (error.is_a?(Hash) ? error['message'] : nil) || parsed['error_description'] || error || response.body
  rescue JSON::ParserError
    response.body.to_s[0, 300]
  end
end
