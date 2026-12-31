# frozen_string_literal: true

require 'test_helper'

# "Connect WhatsApp" on Settings → WhatsApp (Meta's Embedded Signup,
# WhatsappSignup through WhatsappNumbersController#signup / #register): the
# button for pilot companies, the popup's code turned into a number, and
# "Finish setup" for a number Meta has not registered. Meta is
# FakeMetaWhatsapp; Evolution is FakeEvolution.
#
# Not transactional, like WhatsappNumbersTest.
class WhatsappSignupFlowTest < ActionDispatch::IntegrationTest
  include Devise::Test::IntegrationHelpers

  self.use_transactional_tests = false

  COMPANY = 'test'
  HTML = { 'Accept' => 'text/html' }.freeze
  JSON_ACCEPT = { 'Accept' => 'application/json' }.freeze
  WABA = '880000222'
  PNID = '990000222'

  setup do
    Thread.current[:ar_connection_key] = :test
    FakeEvolution.start!
    FakeMetaWhatsapp.start!
    @env = ENV.to_h.slice('META_APP_ID', 'META_APP_SECRET', 'META_WHATSAPP_SIGNUP_CONFIG_ID')
    ENV['META_APP_ID'] = '1100'
    ENV['META_APP_SECRET'] = 'app-secret'
    ENV['META_WHATSAPP_SIGNUP_CONFIG_ID'] = '4400'
    @admin = User.create!(name: 'Signup Admin', email: "signup-admin-#{SecureRandom.hex(3)}@example.com",
                          password: 'secret-pass-1', roles: [:super_admin], company_type: 'testing')
    UserPermission.where(user_id: @admin.id).update_all(can_accessed: true, is_hidden: false)
    @setting = WhatsappSetting.create!(company: COMPANY, cloud_api_enabled: true)
    FakeMetaWhatsapp.answer(%r{/oauth/access_token\z}, { 'access_token' => 'business-token' })
    FakeMetaWhatsapp.answer(%r{/#{WABA}/phone_numbers\z},
                            { 'data' => [{ 'id' => PNID, 'display_phone_number' => '+92 300 1112222', 'verified_name' => 'Signup Shop' }] })
    FakeMetaWhatsapp.answer(%r{/#{WABA}/subscribed_apps\z}, { 'success' => true })
    FakeMetaWhatsapp.answer(%r{/#{PNID}/register\z}, { 'success' => true })
    FakeMetaWhatsapp.answer(%r{/#{PNID}/settings\z}, { 'success' => true })
    FakeMetaWhatsapp.answer(%r{/debug_token\z}, { 'data' => { 'is_valid' => true, 'expires_at' => 60.days.from_now.to_i } })
  end

  teardown do
    FakeEvolution.stop!
    FakeMetaWhatsapp.stop!
    %w[META_APP_ID META_APP_SECRET META_WHATSAPP_SIGNUP_CONFIG_ID].each { |k| @env.key?(k) ? ENV[k] = @env[k] : ENV.delete(k) }
    WhatsappNumber.where(company: COMPANY).delete_all
    WhatsappSetting.where(company: COMPANY).delete_all
    conn = ActiveRecord::Base.connection
    written = (conn.tables - %w[schema_migrations ar_internal_metadata whatsapp_numbers]).select do |table|
      conn.select_value("SELECT 1 FROM #{conn.quote_table_name(table)} LIMIT 1")
    end
    conn.disable_referential_integrity do
      written.each { |table| conn.execute("DELETE FROM #{conn.quote_table_name(table)}") }
    end
  end

  test 'a pilot company sees Connect WhatsApp, not the ID form' do
    sign_in @admin
    get '/settings/whatsapp', headers: HTML

    assert_response :success
    assert_select '[data-wa-signup][data-app-id="1100"][data-config-id="4400"]', 1
    assert_select '[data-wa-signup-start]', /Connect WhatsApp/
    assert_select 'button[data-wa-dialog-open="wa-cloud-new"]', 0, 'only developers get the manual form'

    ENV.delete('META_WHATSAPP_SIGNUP_CONFIG_ID')
    get '/settings/whatsapp', headers: HTML
    assert_select '[data-wa-signup]', 0
    assert_select 'button[data-wa-dialog-open="wa-cloud-new"]', 1, 'without the signup the form is the way in'
  end

  test 'the popup code connects the number and the page opens on it' do
    sign_in @admin
    post '/settings/whatsapp/numbers/signup', headers: JSON_ACCEPT, as: :json,
                                              params: { code: 'one-time-code', waba_id: WABA, phone_number_id: PNID, make_default: '1' }

    assert_response :success
    number = WhatsappNumber.find_by!(company: COMPANY, phone_number_id: PNID)
    assert_equal "/settings/whatsapp#wa-number-#{number.id}", response.parsed_body['redirect']
    assert number.is_default?
    assert_equal 'Signup Shop', number.label
    assert number.registration_pending?
    assert_empty FakeMetaWhatsapp.calls.select { |c| c[:path].end_with?('/register') }, 'the page is not kept waiting for this'

    post response.parsed_body['finish'], headers: JSON_ACCEPT
    assert_response :success
    assert_equal "/settings/whatsapp#wa-number-#{number.id}", response.parsed_body['redirect']
    refute number.reload.registration_pending?
    assert_match(/is connected\. Messages to it now arrive/, flash[:notice])
  end

  test 'a refusal comes back as JSON for the page to show' do
    sign_in @admin
    post '/settings/whatsapp/numbers/signup', headers: JSON_ACCEPT, as: :json,
                                              params: { code: 'one-time-code', waba_id: WABA, phone_number_id: '123456789' }

    assert_response :unprocessable_entity
    assert_match(/not in the WhatsApp account/, response.parsed_body['error'])
    assert_nil WhatsappNumber.find_by(phone_number_id: '123456789')
  end

  test 'outside the pilot nothing is connected' do
    @setting.update!(cloud_api_enabled: false)
    sign_in @admin
    post '/settings/whatsapp/numbers/signup', headers: JSON_ACCEPT, as: :json,
                                              params: { code: 'one-time-code', waba_id: WABA, phone_number_id: PNID }

    assert_nil WhatsappNumber.find_by(phone_number_id: PNID)
    assert_empty FakeMetaWhatsapp.calls
  end

  test 'a number whose token could not be renewed asks for a reconnect' do
    number = WhatsappNumber.create!(company: COMPANY, label: 'Official', provider: 'cloud', phone_number_id: PNID,
                                    waba_id: WABA, instance: "cloud-#{PNID}", access_token: 't',
                                    token_expires_at: 40.days.from_now)
    sign_in @admin
    get '/settings/whatsapp', headers: HTML
    assert_select "#wa-number-#{number.id} [data-wa-token-alert]", 0

    number.update!(token_expires_at: 4.days.from_now)
    get '/settings/whatsapp', headers: HTML
    assert_select "#wa-number-#{number.id} [data-wa-token-alert]", /about to expire.*Connect WhatsApp/m

    number.update!(token_expires_at: 2.days.ago)
    get '/settings/whatsapp', headers: HTML
    assert_select "#wa-number-#{number.id} [data-wa-token-alert]", /has expired/
  end

  test 'a number added by hand is subscribed to the webhook, so its messages arrive' do
    FakeMetaWhatsapp.answer(%r{/#{PNID}\z}, { 'display_phone_number' => '+1 555 182 3330', 'verified_name' => 'Test Number' })
    sign_in @admin

    post '/settings/whatsapp/numbers/cloud', headers: HTML,
                                             params: { whatsapp_number: { label: 'Test', phone_number_id: PNID, waba_id: WABA,
                                                                          access_token: 'manual-token' } }

    number = WhatsappNumber.find_by!(phone_number_id: PNID)
    assert_equal '15551823330', number.phone
    subscribe = FakeMetaWhatsapp.calls.find { |c| c[:path].end_with?("/#{WABA}/subscribed_apps") }
    assert subscribe, 'the account is subscribed to the app'
    assert_equal 'Bearer manual-token', subscribe[:auth]

    FakeMetaWhatsapp.answer(%r{/#{WABA}/subscribed_apps\z}, [403, { 'error' => { 'code' => 200, 'message' => 'Permissions error' } }])
    number.destroy!
    post '/settings/whatsapp/numbers/cloud', headers: HTML,
                                             params: { whatsapp_number: { label: 'Test', phone_number_id: PNID, waba_id: WABA,
                                                                          access_token: 'weak-token' } }
    assert_nil WhatsappNumber.find_by(phone_number_id: PNID), 'a token that cannot subscribe would never receive messages'
    assert_match(/Meta did not accept these details/, flash[:alert])
  end

  test 'Turn on calling asks Meta and says why when it refuses' do
    number = WhatsappNumber.create!(company: COMPANY, label: 'Official', provider: 'cloud', phone_number_id: PNID,
                                    waba_id: WABA, instance: "cloud-#{PNID}", access_token: 't')
    sign_in @admin
    get '/settings/whatsapp', headers: HTML
    assert_select "#wa-number-#{number.id} form[action='/settings/whatsapp/numbers/#{number.id}/calling']", 1

    post "/settings/whatsapp/numbers/#{number.id}/calling", headers: HTML
    assert_match(/Calling is on/, flash[:notice])
    assert_equal 'ENABLED', FakeMetaWhatsapp.calls.last[:body].dig('calling', 'status')

    FakeMetaWhatsapp.answer(%r{/#{PNID}/settings\z}, [400, { 'error' => { 'code' => 138_015, 'message' => 'tier' } }])
    post "/settings/whatsapp/numbers/#{number.id}/calling", headers: HTML
    assert_match(/messaging limit of at least 2,000/, flash[:alert])
  end

  test 'Finish setup registers a number with the PIN it already had' do
    FakeMetaWhatsapp.answer(%r{/#{PNID}/register\z}, [400, { 'error' => { 'code' => 133_005, 'message' => 'PIN Mismatch' } }])
    sign_in @admin
    post '/settings/whatsapp/numbers/signup', headers: JSON_ACCEPT, as: :json,
                                              params: { code: 'one-time-code', waba_id: WABA, phone_number_id: PNID }
    number = WhatsappNumber.find_by!(phone_number_id: PNID)
    post response.parsed_body['finish'], headers: JSON_ACCEPT
    assert_match(/one step is left: The number already has a two-step/, flash[:notice])
    assert number.reload.registration_pending?

    get '/settings/whatsapp', headers: HTML
    assert_select "#wa-number-#{number.id} .crm-badge", 'Setup not finished'
    assert_select "dialog#wa-cloud-register-#{number.id} input[name=pin]", 1

    FakeMetaWhatsapp.answer(%r{/#{PNID}/register\z}, { 'success' => true })
    post "/settings/whatsapp/numbers/#{number.id}/register", params: { pin: '135790' }, headers: HTML

    assert_redirected_to "/settings/whatsapp#wa-number-#{number.id}"
    refute number.reload.registration_pending?
    assert_equal '135790', number.pin
  end
end
