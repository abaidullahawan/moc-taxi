# frozen_string_literal: true

require 'test_helper'

# Meta's Embedded Signup for official numbers (WhatsappSignup): the popup's
# one-time code becomes the business's token, the number it picked is checked
# against what that token reaches, the account's webhooks are pointed at the
# app, and the number is saved and registered. Meta is FakeMetaWhatsapp.
#
# Not transactional: WhatsappNumber opens its own pool.
class WhatsappSignupTest < ActiveSupport::TestCase
  self.use_transactional_tests = false

  COMPANY = 'test_wa_signup_company'
  OTHER = 'test_wa_signup_other'
  WABA = '880000111'
  PNID = '990000111'
  PHONES = { 'data' => [{ 'id' => PNID, 'display_phone_number' => '+92 305 6270409', 'verified_name' => 'Aaz Estate' }] }.freeze

  setup do
    FakeMetaWhatsapp.start!
    @env = ENV.to_h.slice('META_APP_ID', 'META_APP_SECRET')
    ENV['META_APP_ID'] = '1100'
    ENV['META_APP_SECRET'] = 'app-secret'
    FakeMetaWhatsapp.answer(%r{/oauth/access_token\z}, { 'access_token' => 'business-token' })
    FakeMetaWhatsapp.answer(%r{/#{WABA}/phone_numbers\z}, PHONES)
    FakeMetaWhatsapp.answer(%r{/#{WABA}/subscribed_apps\z}, { 'success' => true })
    FakeMetaWhatsapp.answer(%r{/#{PNID}/register\z}, { 'success' => true })
    FakeMetaWhatsapp.answer(%r{/#{PNID}/settings\z}, { 'success' => true })
    @expires = 60.days.from_now.change(usec: 0)
    FakeMetaWhatsapp.answer(%r{/debug_token\z}, { 'data' => { 'is_valid' => true, 'expires_at' => @expires.to_i,
                                                               'granular_scopes' => [] } })
  end

  teardown do
    FakeMetaWhatsapp.stop!
    %w[META_APP_ID META_APP_SECRET].each { |k| @env.key?(k) ? ENV[k] = @env[k] : ENV.delete(k) }
    WhatsappNumber.where(company: [COMPANY, OTHER]).delete_all
  end

  def signup(company = COMPANY)
    WhatsappSignup.new(company: company, user: nil)
  end

  # Both steps the page takes: save the number, then register it.
  def complete(service = signup, **args)
    service.connect(**args).tap { |number| service.finish(number) }
  end

  def calls_to(pattern)
    FakeMetaWhatsapp.calls.select { |c| c[:path].match?(pattern) }
  end

  test 'the popup code and ids become a saved, registered official number' do
    number = complete(code: 'one-time-code', waba_id: WABA, phone_number_id: PNID, make_default: true)

    assert number.persisted?
    assert number.cloud?
    assert_equal 'business-token', number.access_token
    refute_includes number.access_token_ciphertext, 'business-token'
    assert_equal WABA, number.waba_id
    assert_equal '923056270409', number.phone
    assert_equal 'Aaz Estate', number.profile_name
    assert_equal 'Aaz Estate', number.label
    assert_equal "cloud-#{PNID}", number.instance
    assert_equal @expires, number.reload.token_expires_at
    assert number.reload.is_default?
    refute number.registration_pending?

    exchange = calls_to(%r{/oauth/access_token\z}).sole
    assert_equal 'one-time-code', exchange[:query]['code']
    assert_equal '1100', exchange[:query]['client_id']
    assert_nil exchange[:query]['appsecret_proof'], 'the app token carries no proof'
    assert_equal 1, calls_to(%r{/#{WABA}/subscribed_apps\z}).size

    register = calls_to(%r{/#{PNID}/register\z}).sole
    assert_equal 'whatsapp', register[:body]['messaging_product']
    assert_match(/\A\d{6}\z/, register[:body]['pin'])
    assert_equal register[:body]['pin'], number.pin
    assert_equal 'Bearer business-token', register[:auth]
    assert_equal 'ENABLED', calls_to(%r{/#{PNID}/settings\z}).sole[:body].dig('calling', 'status'), 'calling is tried right away'
  end

  test 'a number Meta will not give calling yet is still connected' do
    FakeMetaWhatsapp.answer(%r{/#{PNID}/settings\z}, [400, { 'error' => { 'code' => 138_015, 'message' => 'tier too low' } }])
    number = complete(code: 'one-time-code', waba_id: WABA, phone_number_id: PNID)
    assert number.persisted?
    refute number.registration_pending?
  end

  test 'connect saves the number without waiting for Meta to register it' do
    number = signup.connect(code: 'one-time-code', waba_id: WABA, phone_number_id: PNID)

    assert_empty calls_to(%r{/register\z|/settings\z})
    assert number.reload.registration_pending?, 'a page closed here leaves Finish setup on the card'
    assert signup.finish(number)
    refute number.reload.registration_pending?

    signup.connect(code: 'second-code', waba_id: WABA, phone_number_id: PNID)
    refute number.reload.registration_pending?, 'a registered number connected again is not shown as unfinished'
  end

  test 'when the popup message is lost, the one account and number the token reaches are used' do
    FakeMetaWhatsapp.answer(%r{/debug_token\z}, { 'data' => { 'granular_scopes' => [
      { 'scope' => 'whatsapp_business_management', 'target_ids' => [WABA] },
      { 'scope' => 'whatsapp_business_messaging', 'target_ids' => [WABA] },
      { 'scope' => 'business_management', 'target_ids' => ['123'] }
    ] } })

    number = complete(code: 'one-time-code')

    assert_equal PNID, number.phone_number_id
    assert_equal WABA, number.waba_id
    assert_equal 'business-token', calls_to(%r{/debug_token\z}).sole[:query]['input_token']
  end

  test 'a number outside the shared account is refused and nothing is saved' do
    error = assert_raises(WhatsappSignup::Error) do
      complete(code: 'one-time-code', waba_id: WABA, phone_number_id: '111111111')
    end
    assert_match(/not in the WhatsApp account/, error.message)
    assert_equal 0, WhatsappNumber.where(company: COMPANY).count
    assert_empty calls_to(%r{/register\z})
  end

  test 'a refused code reads as a sentence and saves nothing' do
    FakeMetaWhatsapp.answer(%r{/oauth/access_token\z}, [400, { 'error' => { 'code' => 100, 'message' => 'This authorization code has expired.' } }])

    error = assert_raises(WhatsappCloudApi::Error) { complete(code: 'old-code', waba_id: WABA, phone_number_id: PNID) }
    assert_match(/expired/, error.message)
    assert_equal 0, WhatsappNumber.where(company: COMPANY).count
  end

  test 'a number with its own PIN is saved with setup left to finish, then registered with that PIN' do
    FakeMetaWhatsapp.answer(%r{/#{PNID}/register\z}, [400, { 'error' => { 'code' => 133_005, 'message' => 'Two step verification PIN Mismatch' } }])

    number = complete(code: 'one-time-code', waba_id: WABA, phone_number_id: PNID)
    assert number.registration_pending?
    assert_match(/already has a two-step verification PIN/, number.registration_error)

    FakeMetaWhatsapp.answer(%r{/#{PNID}/register\z}, { 'success' => true })
    assert signup.register(number.reload, '246810')
    refute number.reload.registration_pending?
    assert_equal '246810', number.pin
    assert_equal '246810', calls_to(%r{/#{PNID}/register\z}).last[:body]['pin']

    assert_raises(WhatsappSignup::Error) { signup.register(number, '12ab') }
  end

  test 'connecting again refreshes the token; another company cannot take the number' do
    first = complete(code: 'one-time-code', waba_id: WABA, phone_number_id: PNID)
    first.update!(label: 'Sales line')
    FakeMetaWhatsapp.answer(%r{/oauth/access_token\z}, { 'access_token' => 'fresh-token' })

    again = complete(code: 'second-code', waba_id: WABA, phone_number_id: PNID)
    assert_equal first.id, again.id
    assert_equal 'fresh-token', again.reload.access_token
    assert_equal 'Sales line', again.label
    assert_equal first.pin, calls_to(%r{/#{PNID}/register\z}).last[:body]['pin'], 'the saved PIN is reused'

    error = assert_raises(WhatsappSignup::Error) { complete(signup(OTHER), code: 'x', waba_id: WABA, phone_number_id: PNID) }
    assert_match(/another company/, error.message)
    assert_equal 1, WhatsappNumber.where(phone_number_id: PNID).count
  end

  test 'a token that never expires is saved without an end date' do
    FakeMetaWhatsapp.answer(%r{/debug_token\z}, { 'data' => { 'is_valid' => true, 'expires_at' => 0 } })
    number = complete(code: 'one-time-code', waba_id: WABA, phone_number_id: PNID)
    assert_nil number.reload.token_expires_at
    refute number.token_expiring?
  end

  test 'the daily job renews tokens ending within 15 days, and only those' do
    soon = complete(code: 'one-time-code', waba_id: WABA, phone_number_id: PNID)
    soon.update!(token_expires_at: 5.days.from_now)
    later = WhatsappNumber.create!(company: OTHER, label: 'Later', provider: 'cloud', phone_number_id: '990000999',
                                   waba_id: WABA, instance: 'cloud-990000999', access_token: 'later-token',
                                   token_expires_at: 40.days.from_now)
    FakeMetaWhatsapp.answer(%r{/oauth/access_token\z}, { 'access_token' => 'renewed-token' })

    assert_equal 1, WhatsappTokenRefreshJob.perform_now

    refresh = calls_to(%r{/oauth/access_token\z}).last
    assert_equal 'fb_exchange_token', refresh[:query]['grant_type']
    assert_equal 'true', refresh[:query]['set_token_expires_in_60_days']
    assert_equal 'business-token', refresh[:query]['fb_exchange_token']
    assert_equal 'renewed-token', soon.reload.access_token
    assert_equal @expires, soon.token_expires_at
    assert_equal 'later-token', later.reload.access_token
  end

  test 'a renewal Meta refuses keeps the old token, and the number warns near its end' do
    number = complete(code: 'one-time-code', waba_id: WABA, phone_number_id: PNID)
    number.update!(token_expires_at: 3.days.from_now)
    FakeMetaWhatsapp.answer(%r{/oauth/access_token\z}, [400, { 'error' => { 'code' => 190, 'message' => 'Session has expired' } }])

    assert_equal 0, WhatsappTokenRefreshJob.perform_now
    assert_equal 'business-token', number.reload.access_token
    assert number.token_expiring?
    refute number.token_expired?

    number.update!(token_expires_at: 1.hour.ago)
    assert number.token_expired?
    assert_empty WhatsappTokenRefreshJob.due.where(id: number.id), 'an expired token cannot be renewed'
  end

  test 'the button needs the app and the signup configuration' do
    saved = ENV['META_WHATSAPP_SIGNUP_CONFIG_ID']
    ENV.delete('META_WHATSAPP_SIGNUP_CONFIG_ID')
    refute WhatsappSignup.available?
    ENV['META_WHATSAPP_SIGNUP_CONFIG_ID'] = '4400'
    assert WhatsappSignup.available?
  ensure
    saved ? ENV['META_WHATSAPP_SIGNUP_CONFIG_ID'] = saved : ENV.delete('META_WHATSAPP_SIGNUP_CONFIG_ID')
  end
end
