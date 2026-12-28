# frozen_string_literal: true

# Meta's Embedded Signup for official WhatsApp numbers: the customer clicks
# "Connect WhatsApp" on Settings → WhatsApp, logs in to Facebook in Meta's
# popup, picks (or creates) their business and WhatsApp account, and verifies
# their number by SMS. No IDs or tokens are typed anywhere.
#
#   browser (FB.login with the signup configuration)
#     ├─ authResponse.code          one-time, valid ~30 seconds
#     └─ message WA_EMBEDDED_SIGNUP { phone_number_id, waba_id }
#          └─ POST settings/whatsapp/numbers/signup (WhatsappNumbersController#signup)
#               └─ #connect
#                    1. code → the business's token (exchange_code), and
#                       what Meta says about it (token_info): its accounts
#                       and when it runs out (the signup configuration's
#                       tokens last 60 days; WhatsappTokenRefreshJob renews)
#                    2. which account and number: the popup's ids, checked
#                       against what the token can reach (granted_wabas,
#                       waba_phone_numbers); when the popup's message got lost
#                       and the account holds a single number, that one
#                    3. the account's webhooks to this app (subscribe_app)
#                    4. the number saved (token encrypted), or an existing one
#                       of this company given the new token (reconnecting)
#          └─ POST …/numbers/:id/finish_signup, once that has answered
#               └─ #finish
#                    5. the number registered on the Cloud API with a random
#                       PIN; a failure is kept in registration_error and
#                       Settings offers "Finish setup" (#register)
#
# Server configuration (Puma):
#   META_APP_ID, META_APP_SECRET       as for Lead Automations (MetaGraph)
#   META_WHATSAPP_SIGNUP_CONFIG_ID     the app's "Facebook Login for Business"
#                                      configuration of type WhatsApp Embedded
#                                      Signup (system-user token, never expiring,
#                                      whatsapp_business_management +
#                                      whatsapp_business_messaging)
# Unset = no "Connect WhatsApp" button; the manual form stays for developers.
class WhatsappSignup
  class Error < StandardError; end

  def self.config_id
    ENV['META_WHATSAPP_SIGNUP_CONFIG_ID'].presence
  end

  def self.available?
    MetaGraph.configured? && config_id.present?
  end

  def initialize(company:, user:)
    @company = company.to_s
    @user = user
  end

  # What a new number's card says between #connect and #finish, or for good
  # when the page was closed in between ("Finish setup" then does the rest).
  FINISHING = 'Meta is still registering this number. Reload the page in a minute; if this message stays, press Finish setup.'

  # The saved WhatsappNumber, not yet registered: #finish does that, as its own
  # request, because Meta can take long over it and the page would show nothing
  # meanwhile. Raises Error (or WhatsappCloudApi::Error) with a sentence for the
  # person connecting.
  def connect(code:, waba_id: nil, phone_number_id: nil, make_default: false)
    raise Error, 'Meta did not send a sign-in code. Try connecting again.' if code.blank?

    app = WhatsappCloudApi.as_app
    token = app.exchange_code(code)
    info = token_info(app, token, needed: waba_id.blank?)
    waba_id, phone = pick_number(token, info, waba_id.to_s.strip, phone_number_id.to_s.strip)
    WhatsappCloudApi.new(nil, token: token).subscribe_app(waba_id)

    number = save_number(token, waba_id, phone, WhatsappCloudApi.expires_at(info))
    number.make_default! if make_default
    number
  end

  # Registers a number #connect saved and tries to turn calling on. True when
  # Meta registered it; otherwise see registration_error.
  def finish(number)
    return false unless register(number)

    turn_on_calling(number)
    true
  end

  # Registers number on the Cloud API with pin, or its saved PIN, or a new
  # random one. True when Meta accepted it; otherwise registration_error says
  # why.
  def register(number, pin = nil)
    pin = pin.to_s.strip.presence || number.pin.presence || format('%06d', SecureRandom.random_number(1_000_000))
    raise Error, 'The PIN is 6 digits.' unless pin.match?(/\A\d{6}\z/)

    number.gateway.register(pin)
    number.update!(pin: pin, registration_error: nil)
    true
  rescue WhatsappCloudApi::Error => e
    number.update!(registration_error: e.message.first(255))
    false
  end

  # When token runs out (nil: never, or Meta could not say). For tokens
  # pasted by hand (WhatsappNumbersController#create_cloud / #cloud_token).
  def self.token_expiry(token)
    return unless MetaGraph.configured?

    WhatsappCloudApi.expires_at(WhatsappCloudApi.as_app.token_info(token))
  rescue WhatsappCloudApi::Error => e
    Rails.logger.warn("[WhatsappSignup] token check: #{e.message}")
    nil
  end

  # Swaps number's 60-day token for a fresh one (WhatsappTokenRefreshJob).
  # True when renewed; a failure is logged and the old token kept, which
  # still works until token_expires_at, when Settings asks for a reconnect.
  def self.renew_token(number)
    app = WhatsappCloudApi.as_app
    fresh = app.refresh_token(number.access_token)
    number.access_token = fresh
    number.token_expires_at = WhatsappCloudApi.expires_at(app.token_info(fresh)) || 60.days.from_now
    number.save!
    true
  rescue WhatsappCloudApi::Error => e
    Rails.logger.warn("[WhatsappTokenRefresh] #{number.company} #{number.instance}: #{e.message}")
    false
  end

  private

  # Best effort: Meta refuses until the number's messaging limit is 2,000 a
  # day; Settings has a "Turn on calling" button for later.
  def turn_on_calling(number)
    number.gateway.enable_calling
  rescue WhatsappCloudApi::Error => e
    Rails.logger.info("[WhatsappSignup] calling not turned on for #{number.instance}: #{e.message}")
  end

  # Meta's token_info for the new token. Only fatal when the popup's ids
  # are missing and the accounts have to come from it.
  def token_info(app, token, needed:)
    app.token_info(token)
  rescue WhatsappCloudApi::Error
    raise if needed

    {}
  end

  # [waba_id, phone row] the token can reach.
  def pick_number(token, info, waba_id, phone_number_id)
    if waba_id.blank?
      granted = WhatsappCloudApi.granted_wabas(info)
      raise Error, 'No WhatsApp Business Account was shared during sign-in. Try again and choose one.' if granted.empty?
      raise Error, 'Several WhatsApp accounts were shared. Connect again and finish every step in the popup.' if granted.size > 1

      waba_id = granted.first
    end

    phones = WhatsappCloudApi.new(nil, token: token).waba_phone_numbers(waba_id)
    phone = if phone_number_id.present?
              phones.find { |p| p['id'].to_s == phone_number_id }
            elsif phones.size == 1
              phones.first
            end
    return [waba_id, phone] if phone
    raise Error, 'This WhatsApp account has no phone number yet. Connect again and add one in the popup.' if phones.empty?
    raise Error, 'That number is not in the WhatsApp account that was shared.' if phone_number_id.present?

    raise Error, 'This WhatsApp account has several numbers. Connect again and pick one in the popup.'
  end

  def save_number(token, waba_id, phone, expires_at)
    number = WhatsappNumber.find_by(phone_number_id: phone['id'].to_s)
    raise Error, 'This number is already connected to another company.' if number && number.company != @company

    number ||= WhatsappNumber.new(company: @company, created_by_id: @user&.id, provider: 'cloud',
                                  phone_number_id: phone['id'].to_s,
                                  instance: WhatsappNumber.cloud_instance_name(phone['id']))
    number.waba_id = waba_id
    number.access_token = token
    number.token_expires_at = expires_at
    number.phone = phone['display_phone_number'].to_s.delete('^0-9').first(20).presence || number.phone
    number.profile_name = phone['verified_name'].to_s.first(255).presence || number.profile_name
    # A number registered before (it has a PIN) keeps working while it is
    # connected again, so only a new one starts out as unfinished.
    number.registration_error = FINISHING if number.pin.blank?
    number.label = number.label.presence || number.profile_name.to_s.first(60).presence || 'Official WhatsApp'
    raise Error, number.errors.full_messages.to_sentence unless number.save

    number
  end
end
