# frozen_string_literal: true

require 'test_helper'
require 'minitest/mock'

# WhatsApp voice calls on a QR-linked number through the wa_voice service
# (WaVoice): its signed events become WhatsappCall records (WaVoiceEvents),
# the app hands browsers signed tickets for a call's audio, Decline and End
# call reach wa_voice, and the number's calling link is kept on Settings →
# WhatsApp. wa_voice itself is stood in for by signed requests and stubs.
#
# Not transactional, like WhatsappCallsTest: User and the WhatsApp tables open
# their own pools.
class WaVoiceCallsTest < ActionDispatch::IntegrationTest
  include Devise::Test::IntegrationHelpers
  include ActionCable::TestHelper

  self.use_transactional_tests = false

  COMPANY = 'test'
  CUSTOMER = '923001234567'
  SECRET = 'wa-voice-test-secret-0123456789abcdef'
  JSON_ACCEPT = { 'Accept' => 'application/json' }.freeze
  HTML = { 'Accept' => 'text/html' }.freeze

  setup do
    Thread.current[:ar_connection_key] = :test
    @secret_was = ENV.fetch('WA_VOICE_SECRET', nil)
    ENV['WA_VOICE_SECRET'] = SECRET
    FakeEvolution.start!
    @admin = User.create!(name: 'Voice Admin', email: "voice-admin-#{SecureRandom.hex(3)}@example.com",
                          password: 'secret-pass-1', roles: [:super_admin], company_type: 'testing')
    UserPermission.where(user_id: @admin.id).update_all(can_accessed: true, is_hidden: false)
    @number = WhatsappNumber.create!(company: COMPANY, label: 'Sales', instance: "mocpos-test-voice-#{SecureRandom.hex(2)}",
                                     phone: '923110000000', is_default: true, voice_linked_at: Time.current)
    @stream = WhatsappLive.stream(@number.instance)
  end

  teardown do
    ENV['WA_VOICE_SECRET'] = @secret_was
    FakeEvolution.stop!
    WhatsappCall.where(company: COMPANY).delete_all
    WhatsappMessage.where(company: COMPANY).delete_all
    WhatsappNumber.where(company: COMPANY).delete_all
    WhatsappCallRingerHelper.forget(COMPANY)
    conn = ActiveRecord::Base.connection
    written = (conn.tables - %w[schema_migrations ar_internal_metadata]).select do |table|
      conn.select_value("SELECT 1 FROM #{conn.quote_table_name(table)} LIMIT 1")
    end
    conn.disable_referential_integrity do
      written.each { |table| conn.execute("DELETE FROM #{conn.quote_table_name(table)}") }
    end
  end

  # An event as wa_voice posts it.
  def hook(data, secret: SECRET)
    body = { 'line' => @number.id, 'at' => Time.current.to_i }.merge(data).to_json
    post '/wa-voice-events', params: body,
                             headers: { 'Content-Type' => 'application/json',
                                        WaVoice::HEADER => OpenSSL::HMAC.hexdigest('SHA256', secret, body) }
  end

  # A ticket's payload, after checking its signature as wa_voice does.
  def read_ticket(ticket)
    payload, mac = ticket.split('.')
    assert_equal Base64.urlsafe_encode64(OpenSSL::HMAC.digest('SHA256', SECRET, payload), padding: false), mac
    JSON.parse(Base64.urlsafe_decode64(payload))
  end

  def ringer_config
    node = css_select('#wr-call-config').first
    node && JSON.parse(node.text)
  end

  test 'events count only with wa_voice\'s signature' do
    hook({ 'event' => 'incoming', 'call_id' => 'FORGED', 'phone' => CUSTOMER }, secret: 'x' * 40)
    assert_response :unauthorized

    ENV['WA_VOICE_SECRET'] = nil
    hook({ 'event' => 'incoming', 'call_id' => 'FORGED', 'phone' => CUSTOMER }, secret: '')
    assert_response :unauthorized
    assert_not WhatsappCall.exists?(call_id: 'FORGED')
  end

  test 'an incoming call rings, is answered in the app with an audio ticket, and ends in the chat' do
    events = capture_broadcasts(@stream) { hook({ 'event' => 'incoming', 'call_id' => 'IN1', 'phone' => CUSTOMER }) }
    assert_response :no_content
    call = WhatsappCall.find_by!(call_id: 'IN1')
    assert_equal ['inbound', 'ringing', CUSTOMER, @number.id], [call.direction, call.status, call.phone, call.whatsapp_number_id]
    assert_equal 'incoming', events.sole['event']
    assert events.sole['call']['voice'], 'the chat box leaves it to the call island'

    sign_in @admin
    get '/whatsapp-chats/calls/ringing', headers: JSON_ACCEPT
    assert_equal ['IN1'], response.parsed_body['calls'].map { |c| c['id'] }

    post '/whatsapp-chats/calls/IN1/answer', headers: JSON_ACCEPT
    assert_response :success
    voice = response.parsed_body['voice']
    assert_equal 'ws://127.0.0.1:3077/ws', voice['ws']
    ticket = read_ticket(voice['ticket'])
    assert_equal({ 'op' => 'answer', 'line' => @number.id, 'call' => 'IN1', 'user' => @admin.id },
                 ticket.slice('op', 'line', 'call', 'user'))
    assert_operator ticket['exp'], :>, Time.current.to_i
    assert_equal 'answering', call.reload.status

    hook({ 'event' => 'answered', 'call_id' => 'IN1', 'user' => @admin.id })
    assert_equal 'answered', call.reload.status
    assert call.answered_at

    hook({ 'event' => 'ended', 'call_id' => 'IN1', 'reason' => 'hangup', 'duration' => 65 })
    call.reload
    assert_equal ['ended', 65], [call.status, call.duration]
    line = WhatsappMessage.where(instance: @number.instance, kind: 'call').order(:id).last
    assert_equal '📞 Incoming voice call · 1:05', line.body
  end

  test 'Decline asks wa_voice to reject the ringing call' do
    hook({ 'event' => 'incoming', 'call_id' => 'IN2', 'phone' => CUSTOMER })
    sign_in @admin
    asked = []
    WaVoice.stub(:end_call, ->(number, id, how) { asked << [number.id, id, how] && {} }) do
      post '/whatsapp-chats/calls/IN2/reject', headers: JSON_ACCEPT
    end
    assert_response :success
    assert_equal [[@number.id, 'IN2', 'reject']], asked
    assert_equal 'rejected', WhatsappCall.find_by!(call_id: 'IN2').status

    # wa_voice's own "ended" afterwards changes nothing.
    hook({ 'event' => 'ended', 'call_id' => 'IN2', 'reason' => 'rejected' })
    assert_equal 'rejected', WhatsappCall.find_by!(call_id: 'IN2').status
  end

  test 'a call picked up on the phone itself is not a missed call' do
    hook({ 'event' => 'incoming', 'call_id' => 'IN3', 'phone' => CUSTOMER })
    hook({ 'event' => 'ended', 'call_id' => 'IN3', 'reason' => 'accepted_elsewhere' })
    call = WhatsappCall.find_by!(call_id: 'IN3')
    assert_equal ['ended', 'Answered on the phone'], [call.status, call.error]
    assert call.answered_on_phone?
    assert_equal '📞 Incoming voice call · answered on the phone',
                 WhatsappMessage.where(instance: @number.instance, kind: 'call').order(:id).last.body
    assert_equal 'WhatsApp voice call on Sales · answered on the phone (length unknown)', WhatsappCallLogJob.notes(call, @number)
    assert_equal 'INCOMING', WhatsappCallLogJob.call_type(call)
  end

  test 'the Call button gets a dial ticket, and wa_voice reports the call it placed' do
    sign_in @admin
    post '/whatsapp-chats/calls', params: { jid: "#{CUSTOMER}@s.whatsapp.net", name: 'Ali' }, headers: JSON_ACCEPT, as: :json
    assert_response :success
    ticket = read_ticket(response.parsed_body['voice']['ticket'])
    assert_equal({ 'op' => 'dial', 'line' => @number.id, 'to' => CUSTOMER, 'user' => @admin.id, 'name' => 'Ali' },
                 ticket.slice('op', 'line', 'to', 'user', 'name'))
    assert_not WhatsappCall.exists?(company: COMPANY), 'the record waits for the call to be placed'

    events = capture_broadcasts(@stream) do
      hook({ 'event' => 'outgoing', 'call_id' => 'OUT1', 'phone' => CUSTOMER, 'user' => @admin.id, 'name' => 'Ali' })
    end
    call = WhatsappCall.find_by!(call_id: 'OUT1')
    assert_equal ['outbound', 'calling', @admin.id, 'Ali'], [call.direction, call.status, call.started_by_user_id, call.push_name]
    assert_equal 'outgoing', events.sole['event']

    hook({ 'event' => 'ringing', 'call_id' => 'OUT1' })
    assert_equal 'ringing', call.reload.status
    hook({ 'event' => 'ended', 'call_id' => 'OUT1', 'reason' => 'rejected' })
    assert_equal 'rejected', call.reload.status
    assert_equal '📞 Voice call declined', WhatsappMessage.where(instance: @number.instance, kind: 'call').order(:id).last.body
  end

  test 'a lost connection reads as a failed call' do
    hook({ 'event' => 'outgoing', 'call_id' => 'OUT2', 'phone' => CUSTOMER, 'user' => @admin.id })
    hook({ 'event' => 'ended', 'call_id' => 'OUT2', 'reason' => 'media_lost' })
    call = WhatsappCall.find_by!(call_id: 'OUT2')
    assert_equal 'failed', call.status
    assert_match(/audio connection was lost/, call.error)
  end

  test 'linked and logged_out keep the number\'s calling link' do
    @number.update!(voice_linked_at: nil)
    assert_not @number.voice?

    hook({ 'event' => 'linked', 'phone' => '923110000000' })
    assert @number.reload.voice?
    assert_equal '923110000000', @number.voice_phone

    hook({ 'event' => 'logged_out' })
    assert_nil @number.reload.voice_linked_at
  end

  test 'voice numbers ring on every page, with a dial path; not without wa_voice' do
    sign_in @admin
    get '/settings/whatsapp', headers: HTML
    number = ringer_config['numbers'].sole
    assert_equal ['voice', "/whatsapp-chats/calls?wa_number=#{@number.id}"], [number['engine'], number['dial']]

    ENV['WA_VOICE_SECRET'] = nil
    WhatsappCallRingerHelper.forget(COMPANY)
    get '/settings/whatsapp', headers: HTML
    assert_nil ringer_config
  end

  # ── call recording ────────────────────────────────────────────────────

  def staff_user(name)
    user = User.create!(name: name, email: "voice-#{SecureRandom.hex(3)}@example.com", password: 'secret-pass-1',
                        roles: [:staff], company_type: 'testing', created_by_id: @admin.id)
    UserPermission.where(user_id: user.id).update_all(can_accessed: true, is_hidden: false)
    user
  end

  def recorded_call(id, user: @admin)
    hook({ 'event' => 'outgoing', 'call_id' => id, 'phone' => CUSTOMER, 'user' => user.id, 'name' => 'Ali' })
    hook({ 'event' => 'answered', 'call_id' => id })
    hook({ 'event' => 'ended', 'call_id' => id, 'reason' => 'hangup', 'duration' => 42 })
    hook({ 'event' => 'recorded', 'call_id' => id, 'format' => 'm4a', 'size' => 12_345, 'duration' => 42 })
    WhatsappCall.find_by!(call_id: id)
  end

  test 'calls are recorded only while Record calls is on' do
    sign_in @admin
    post '/whatsapp-chats/calls', params: { jid: "#{CUSTOMER}@s.whatsapp.net" }, headers: JSON_ACCEPT, as: :json
    assert_not read_ticket(response.parsed_body['voice']['ticket']).key?('rec'), 'off by default'

    patch '/settings/whatsapp', params: { whatsapp_setting: { call_recording: '1' } }, headers: HTML
    assert_redirected_to '/settings/whatsapp#wa-calls'
    assert WhatsappSetting.call_recording?(COMPANY)

    post '/whatsapp-chats/calls', params: { jid: "#{CUSTOMER}@s.whatsapp.net" }, headers: JSON_ACCEPT, as: :json
    assert_equal true, read_ticket(response.parsed_body['voice']['ticket'])['rec']

    hook({ 'event' => 'incoming', 'call_id' => 'INR', 'phone' => CUSTOMER })
    post '/whatsapp-chats/calls/INR/answer', headers: JSON_ACCEPT
    assert_equal true, read_ticket(response.parsed_body['voice']['ticket'])['rec'], 'answered calls too'

    patch '/settings/whatsapp', params: { whatsapp_setting: { call_recording: '0' } }, headers: HTML
    assert_not WhatsappSetting.call_recording?(COMPANY)
    post '/whatsapp-chats/calls', params: { jid: "#{CUSTOMER}@s.whatsapp.net" }, headers: JSON_ACCEPT, as: :json
    assert_not read_ticket(response.parsed_body['voice']['ticket']).key?('rec')
  end

  test 'only an admin turns call recording on' do
    sign_in staff_user('Voice Staff')
    patch '/settings/whatsapp', params: { whatsapp_setting: { call_recording: '1' } }, headers: HTML
    assert_redirected_to root_path
    assert_not WhatsappSetting.call_recording?(COMPANY)
  end

  test 'wa_voice reports a saved recording; anything but m4a or wav is ignored' do
    call = recorded_call('REC1')
    assert call.recording?
    assert_equal ['m4a', 12_345, 'audio/mp4'], [call.recording_format, call.recording_size, call.recording_type]

    hook({ 'event' => 'outgoing', 'call_id' => 'REC2', 'phone' => CUSTOMER, 'user' => @admin.id })
    hook({ 'event' => 'recorded', 'call_id' => 'REC2', 'format' => 'exe', 'size' => 1 })
    assert_not WhatsappCall.find_by!(call_id: 'REC2').recording?
  end

  test 'a recording plays for admins and the agent on the call, through wa_voice' do
    agent = staff_user('Voice Agent')
    other = staff_user('Voice Other')
    call = recorded_call('REC3', user: agent)
    asked = []
    fetch = lambda do |number, id, range: nil|
      asked << [number.id, id, range]
      [206, 'abc', 'bytes 0-2/3']
    end

    WaVoice.stub(:recording, fetch) do
      sign_in @admin
      get '/whatsapp-chats/calls/REC3/recording', headers: { 'Range' => 'bytes=0-' }
      assert_response 206
      assert_equal 'abc', response.body
      assert_equal 'audio/mp4', response.media_type
      assert_equal ['bytes', 'bytes 0-2/3'], response.headers.values_at('Accept-Ranges', 'Content-Range')
      assert_equal [[@number.id, 'REC3', 'bytes=0-']], asked

      sign_in agent
      get '/whatsapp-chats/calls/REC3/recording'
      assert_response 206

      sign_in other
      get '/whatsapp-chats/calls/REC3/recording'
      assert_response :forbidden
    end
    assert_equal 2, asked.size, 'nothing fetched for someone not allowed'

    sign_in @admin
    get '/whatsapp-chats/calls/NOPE/recording', headers: JSON_ACCEPT
    assert_response :not_found
    hook({ 'event' => 'outgoing', 'call_id' => 'NOREC', 'phone' => CUSTOMER, 'user' => @admin.id })
    get '/whatsapp-chats/calls/NOREC/recording'
    assert_response :not_found
    assert call.reload.recording?
  end

  test 'an admin deletes a recording on wa_voice and here' do
    call = recorded_call('REC4')
    sign_in staff_user('Voice Staff')
    delete '/whatsapp-chats/calls/REC4/recording', headers: JSON_ACCEPT
    assert_response :forbidden

    deleted = []
    sign_in @admin
    WaVoice.stub(:delete_recording, ->(number, id) { deleted << [number.id, id] && {} }) do
      delete '/whatsapp-chats/calls/REC4/recording', headers: JSON_ACCEPT
    end
    assert_response :success
    assert_equal [[@number.id, 'REC4']], deleted
    assert_not call.reload.recording?
  end

  test 'Settings shows the Calls section: recording switch, calls by agent, recent calls with players' do
    recorded_call('REC5')
    hook({ 'event' => 'incoming', 'call_id' => 'MISS1', 'phone' => CUSTOMER })
    hook({ 'event' => 'ended', 'call_id' => 'MISS1', 'reason' => 'timeout' })
    hook({ 'event' => 'incoming', 'call_id' => 'PHONE1', 'phone' => CUSTOMER })
    hook({ 'event' => 'ended', 'call_id' => 'PHONE1', 'reason' => 'accepted_elsewhere' })

    sign_in @admin
    get '/settings/whatsapp', headers: HTML
    assert_response :success
    assert_select '.wa-set-nav a[href="#wa-calls"]'
    assert_select '#wa-recording [data-wa-recording-state]', 'Off'
    assert_select "#wa-recording form input[name='whatsapp_setting[call_recording]'][value='1']"
    assert_select '#wa-call-report .wa-call-totals dd', 6
    assert_select '#wa-call-report [data-wa-call-agents] tbody tr', 1
    assert_select '#wa-call-report [data-wa-call-agents] tbody th', /Voice Admin/
    assert_select '#wa-recent-calls .wa-cl-row', 3
    assert_select '#wa-recent-calls audio[src="/whatsapp-chats/calls/REC5/recording"]', 1
    assert_select '#wa-recent-calls .wa-cl-outcome', /Answered on the phone/
    assert_select '#wa-recent-calls .wa-cl-outcome', /Missed/

    report = WhatsappCallActivity.for(COMPANY)
    assert_equal({ calls: 3, incoming: 2, outgoing: 1, missed: 1, on_phone: 1, talk: 42, recorded: 1 }, report.totals)
    row = report.rows.sole
    assert_equal [@admin.id, 1, 1, 0, 42, 100], [row.user_id, row.outgoing, row.connected, row.incoming, row.talk, row.connect_rate]
  end

  test 'Settings keeps the calling link in step with wa_voice, and turns it off' do
    @number.update!(voice_linked_at: nil)
    sign_in @admin
    WaVoice.stub(:status, { 'state' => 'connected', 'phone' => '923119999999' }) do
      get "/settings/whatsapp/numbers/#{@number.id}/voice_status", headers: JSON_ACCEPT
    end
    assert_response :success
    assert_equal 'connected', response.parsed_body['state']
    assert_match(/not this number's phone/, response.parsed_body['warning'])
    assert @number.reload.voice_linked_at

    unlinked = false
    WaVoice.stub(:unlink, ->(_n) { unlinked = true }) do
      delete "/settings/whatsapp/numbers/#{@number.id}/voice_unlink", headers: HTML
    end
    assert_redirected_to "/settings/whatsapp#wa-number-#{@number.id}"
    assert unlinked
    assert_nil @number.reload.voice_linked_at
  end
end
