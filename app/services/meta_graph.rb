# frozen_string_literal: true

require 'net/http'

# Meta Graph API calls for Lead Automations (LeadFlow): the Facebook login,
# Pages, lead forms, the Page's leadgen subscription and the leads themselves.
#
# Server-wide configuration, from the environment (Puma AND Sidekiq):
#   META_APP_ID                the Meta app's ID
#   META_APP_SECRET            its secret: signs appsecret_proof and checks
#                              the webhook's X-Hub-Signature-256
#   META_WEBHOOK_VERIFY_TOKEN  any string; typed into the app's Webhooks
#                              settings so Meta can verify the callback URL
#   META_GRAPH_VERSION         optional, default DEFAULT_VERSION
#   META_LOGIN_CONFIG_ID       the "Facebook Login for Business" configuration
#                              (Business-type apps). Its permissions replace
#                              SCOPES; unset = classic login with SCOPES.
#
# Every call sends appsecret_proof, so a stolen token is useless without the
# app secret (and the app can turn on "Require app secret").
class MetaGraph
  class Error < StandardError
    attr_reader :code, :subcode

    def initialize(message, code: nil, subcode: nil)
      super(message)
      @code = code
      @subcode = subcode
    end

    # The token is dead (expired, password changed, app removed): the user
    # must connect Facebook again; retrying will not help.
    def auth?
      code.to_i == 190 || [458, 459, 460, 463, 464, 467].include?(subcode.to_i)
    end

    # Rate limits and Meta-side hiccups, worth retrying.
    def transient?
      [1, 2, 4, 17, 32, 341, 613].include?(code.to_i) || code.to_i.zero?
    end
  end

  DEFAULT_VERSION = 'v26.0'
  SCOPES = %w[pages_show_list pages_read_engagement pages_manage_metadata pages_manage_ads leads_retrieval ads_management].freeze
  # Messenger + Instagram inbox (SocialInbox): Pages, their linked Instagram
  # account, and both channels' messages.
  INBOX_SCOPES = %w[pages_show_list pages_manage_metadata pages_read_engagement pages_messaging
                    instagram_basic instagram_manage_messages business_management].freeze
  # A Page subscribed for the inbox gets these webhook fields (MetaPageSubscription).
  MESSAGING_FIELDS = %w[messages messaging_postbacks message_echoes message_deliveries message_reads].freeze
  LEAD_FIELDS = 'id,created_time,field_data,form_id,ad_id,ad_name,adset_name,campaign_name,platform,is_organic'
  LEAD_FIELDS_BASIC = 'id,created_time,field_data,form_id,ad_id'

  def self.configured?
    app_id.present? && app_secret.present?
  end

  def self.app_id
    ENV['META_APP_ID'].presence
  end

  def self.app_secret
    ENV['META_APP_SECRET'].presence
  end

  def self.verify_token
    ENV['META_WEBHOOK_VERIFY_TOKEN'].presence
  end

  def self.version
    ENV['META_GRAPH_VERSION'].presence || DEFAULT_VERSION
  end

  # --- Facebook login -------------------------------------------------------

  def self.login_config_id
    ENV['META_LOGIN_CONFIG_ID'].presence
  end

  # The inbox's own Facebook Login for Business configuration, with the
  # messaging permissions (INBOX_SCOPES). Unset = classic login with them.
  def self.inbox_login_config_id
    ENV['META_INBOX_LOGIN_CONFIG_ID'].presence
  end

  # Facebook Login for Business takes a configuration ID (set up in the app's
  # dashboard with the permissions and Pages) instead of a scope list, and
  # ignores scope; classic Facebook Login does not understand config_id.
  #
  # purpose: :leads (Lead Automations) or :inbox (Messenger / Instagram inbox,
  # SocialPagesController), each with its own configuration and permissions.
  def self.oauth_url(redirect_uri:, state:, purpose: :leads)
    query = { client_id: app_id, redirect_uri: redirect_uri, state: state, response_type: 'code' }
    config_id = purpose == :inbox ? inbox_login_config_id : login_config_id
    if config_id
      query[:config_id] = config_id
    else
      query.merge!(scope: (purpose == :inbox ? INBOX_SCOPES : SCOPES).join(','), auth_type: 'rerequest')
    end
    "https://www.facebook.com/#{version}/dialog/oauth?#{query.to_query}"
  end

  # code → long-lived user token. Returns { token:, expires_at: }.
  def self.exchange_code(code, redirect_uri:)
    short = new(nil).get('oauth/access_token', client_id: app_id, client_secret: app_secret,
                                               redirect_uri: redirect_uri, code: code)
    long = new(nil).get('oauth/access_token', grant_type: 'fb_exchange_token', client_id: app_id,
                                              client_secret: app_secret, fb_exchange_token: short['access_token'])
    expires_in = long['expires_in'].to_i
    { token: long['access_token'], expires_at: expires_in.positive? ? expires_in.seconds.from_now : nil }
  end

  # The webhook's X-Hub-Signature-256: "sha256=<hex HMAC of the raw body>".
  def self.valid_signature?(raw_body, header)
    return false if app_secret.blank? || header.blank?

    expected = "sha256=#{OpenSSL::HMAC.hexdigest('SHA256', app_secret, raw_body.to_s)}"
    ActiveSupport::SecurityUtils.secure_compare(expected, header.to_s)
  end

  # --- Instance: calls made with one token ----------------------------------

  def initialize(token)
    @token = token
  end

  def me
    get('me', fields: 'id,name,picture.type(large){url}')
  end

  # Pages the user can manage, each with its own (non-expiring, when derived
  # from a long-lived user token) Page token.
  def pages
    paged('me/accounts', fields: 'id,name,access_token,tasks,picture{url}', limit: 100)
  end

  def page(page_id)
    get(page_id.to_s, fields: 'id,name,access_token,picture{url}')
  end

  # With a Page token.
  def forms(page_id)
    paged("#{page_id}/leadgen_forms", fields: 'id,name,status,leads_count,created_time', limit: 100)
  end

  def form(form_id)
    get(form_id.to_s, fields: 'id,name,status,leads_count,questions')
  end

  def lead(leadgen_id)
    get(leadgen_id.to_s, fields: LEAD_FIELDS)
  rescue Error => e
    # Ad, ad set and campaign names need ads access on the ad account; a Page
    # admin without it still gets the answers.
    raise if e.auth?

    get(leadgen_id.to_s, fields: LEAD_FIELDS_BASIC)
  end

  # Leads of a form created after `since` (Time), newest first, up to limit.
  def form_leads(form_id, since: nil, limit: 500)
    params = { fields: LEAD_FIELDS_BASIC, limit: 100 }
    if since
      params[:filtering] = [{ field: 'time_created', operator: 'GREATER_THAN', value: since.to_i }].to_json
    end
    paged("#{form_id}/leads", **params).first(limit)
  end

  # Replaces the app's webhook fields on the Page. Lead Automations and the
  # inbox share one subscription, so callers go through MetaPageSubscription,
  # which works out the fields both need.
  def subscribe_page(page_id, fields = %w[leadgen])
    post("#{page_id}/subscribed_apps", subscribed_fields: Array(fields).join(','))
  end

  # --- Messenger / Instagram inbox (with a Page token) ----------------------

  # The Instagram professional account linked to the Page, or nil.
  def page_instagram(page_id)
    get(page_id.to_s, fields: 'instagram_business_account{id,username,name,profile_picture_url}')['instagram_business_account']
  end

  # Sends text to recipient_id (a PSID or IGSID) from the Page. tag:
  # 'HUMAN_AGENT' outside the 24-hour window. Returns Meta's message id.
  def send_text(page_id, recipient_id, text, tag: nil)
    params = { recipient: { id: recipient_id.to_s }.to_json, message: { text: text.to_s }.to_json }
    if tag
      params.merge!(messaging_type: 'MESSAGE_TAG', tag: tag)
    else
      params[:messaging_type] = 'RESPONSE'
    end
    post("#{page_id}/messages", **params)['message_id']
  end

  # "Seen" on the person's side. Best effort; Instagram may refuse it.
  def mark_seen(page_id, recipient_id)
    post("#{page_id}/messages", recipient: { id: recipient_id.to_s }.to_json, sender_action: 'mark_seen')
  end

  CONVERSATION_FIELDS = 'id,updated_time,participants'
  MESSAGE_FIELDS = 'id,message,from,to,created_time,attachments{id,mime_type,name,image_data{url},file_url,video_data{url}}'
  MESSAGE_FIELDS_BASIC = 'id,message,from,to,created_time'

  # The Page's latest conversations on platform ('messenger' | 'instagram'),
  # newest first, up to limit. user_id: only the chat with that person.
  def conversations(page_id, platform:, limit: 50, user_id: nil)
    params = { platform: platform, fields: CONVERSATION_FIELDS, limit: [limit, 50].min }
    params[:user_id] = user_id if user_id
    paged("#{page_id}/conversations", max: (limit / 50.0).ceil, **params).first(limit)
  end

  # A conversation's latest messages, newest first. Instagram's messages do
  # not all take the attachment fields, so a refusal retries without them.
  def conversation_messages(conversation_id, limit: 50)
    paged("#{conversation_id}/messages", max: 1, fields: MESSAGE_FIELDS, limit: limit)
  rescue Error => e
    raise if e.auth? || e.transient?

    paged("#{conversation_id}/messages", max: 1, fields: MESSAGE_FIELDS_BASIC, limit: limit)
  end

  # A person's name and picture. Messenger: needs "Business Asset User
  # Profile Access"; Instagram: name / username. Returns {} when refused.
  def profile(user_id, channel)
    fields = channel == 'instagram' ? 'name,username,profile_pic' : 'first_name,last_name,name,profile_pic'
    get(user_id.to_s, fields: fields)
  rescue Error => e
    raise if e.auth?

    {}
  end

  def unsubscribe_page(page_id)
    request(Net::HTTP::Delete, "#{page_id}/subscribed_apps", {})
  end

  def get(path, **params)
    request(Net::HTTP::Get, path, params)
  end

  def post(path, **params)
    request(Net::HTTP::Post, path, params)
  end

  private

  # Follows the `after` cursor up to `max` pages. (paging.next is not used: it
  # carries the token but not appsecret_proof.)
  def paged(path, max: 20, **params)
    out = []
    body = get(path, **params)
    max.times do
      out.concat(Array(body['data']))
      after = body.dig('paging', 'cursors', 'after')
      break if after.blank? || body.dig('paging', 'next').blank?

      body = get(path, **params, after: after)
    end
    out
  end

  def request(klass, path, params)
    params = params.dup
    if @token.present?
      params[:access_token] = @token
      params[:appsecret_proof] = OpenSSL::HMAC.hexdigest('SHA256', self.class.app_secret.to_s, @token)
    end
    uri = URI("https://graph.facebook.com/#{self.class.version}/#{path}")
    if klass == Net::HTTP::Get || klass == Net::HTTP::Delete
      uri.query = params.to_query
      req = klass.new(uri)
    else
      req = klass.new(uri)
      req.set_form_data(params)
    end
    fetch(uri, req)
  end

  def fetch(uri, req)
    res = Net::HTTP.start(uri.host, uri.port, use_ssl: true, open_timeout: 8, read_timeout: 20) { |http| http.request(req) }
    body = JSON.parse(res.body.presence || '{}')
    if (err = body['error'])
      raise Error.new(err['error_user_msg'].presence || err['message'].presence || 'Facebook returned an error',
                      code: err['code'], subcode: err['error_subcode'])
    end
    raise Error.new("Facebook returned HTTP #{res.code}", code: 0) unless res.is_a?(Net::HTTPSuccess)

    body
  rescue JSON::ParserError
    raise Error.new('Facebook returned an unreadable response', code: 0)
  rescue Net::OpenTimeout, Net::ReadTimeout, SocketError, Errno::ECONNREFUSED, Errno::ECONNRESET, OpenSSL::SSL::SSLError => e
    raise Error.new("Could not reach Facebook (#{e.class.name.demodulize})", code: 0)
  end
end
