# frozen_string_literal: true

require 'test_helper'

# WhatsApp voice calls on an official number (WhatsappCall): Meta's calls
# webhook rings the docks, the first user to answer takes the call and the
# browser's SDP answer reaches Meta as pre_accept + accept; declines, misses
# and outgoing calls end up in the chat. Meta is FakeMetaWhatsapp; the browser
# side (WebRTC) is only stood in for by SDP strings.
#
# Not transactional, like WhatsappNumbersTest: User and the WhatsApp tables
# open their own pools.
class WhatsappCallsTest < ActionDispatch::IntegrationTest
  include Devise::Test::IntegrationHelpers
  include ActionCable::TestHelper

  self.use_transactional_tests = false

  COMPANY = 'test'
  PNID = '555000222'
  BUSINESS = '15550001111'
  CUSTOMER = '923001234567'
  JSON_ACCEPT = { 'Accept' => 'application/json' }.freeze
  OFFER = "v=0\r\no=- 1 2 IN IP4 127.0.0.1\r\ns=caller offer\r\n"
  ANSWER = "v=0\r\no=- 3 4 IN IP4 127.0.0.1\r\ns=browser answer\r\n"

  setup do
    Thread.current[:ar_connection_key] = :test
    FakeMetaWhatsapp.start!
    @admin = User.create!(name: 'Call Admin', email: "call-admin-#{SecureRandom.hex(3)}@example.com",
                          password: 'secret-pass-1', roles: [:super_admin], company_type: 'testing')
    @colleague = User.create!(name: 'Call Colleague', email: "call-col-#{SecureRandom.hex(3)}@example.com",
                              password: 'secret-pass-1', roles: [:super_admin], company_type: 'testing')
    UserPermission.where(user_id: [@admin.id, @colleague.id]).update_all(can_accessed: true, is_hidden: false)
    WhatsappSetting.create!(company: COMPANY, cloud_api_enabled: true)
    @number = WhatsappNumber.create!(company: COMPANY, label: 'Official', provider: 'cloud', phone_number_id: PNID,
                                     waba_id: '777000222', instance: WhatsappNumber.cloud_instance_name(PNID),
                                     access_token: 'call-token', phone: BUSINESS, is_default: true)
    @stream = WhatsappLive.stream(@number.instance)
  end

  teardown do
    FakeMetaWhatsapp.stop!
    WhatsappCall.where(company: COMPANY).delete_all
    WhatsappMessage.where(company: COMPANY).delete_all
    WhatsappSetting.where(company: COMPANY).delete_all
    WhatsappNumber.where(company: COMPANY).delete_all
    conn = ActiveRecord::Base.connection
    written = (conn.tables - %w[schema_migrations ar_internal_metadata]).select do |table|
      conn.select_value("SELECT 1 FROM #{conn.quote_table_name(table)} LIMIT 1")
    end
    conn.disable_referential_integrity do
      written.each { |table| conn.execute("DELETE FROM #{conn.quote_table_name(table)}") }
    end
  end

  def calls_webhook(call)
    { 'object' => 'whatsapp_business_account', 'entry' => [{ 'changes' => [{ 'field' => 'calls', 'value' => {
      'messaging_product' => 'whatsapp',
      'metadata' => { 'display_phone_number' => BUSINESS, 'phone_number_id' => PNID },
      'contacts' => [{ 'wa_id' => CUSTOMER, 'profile' => { 'name' => 'Ali Caller' } }],
      'calls' => [call]
    } }] }] }
  end

  def ring(id)
    WhatsappCloudEvents.capture(calls_webhook('id' => id, 'from' => CUSTOMER, 'to' => BUSINESS, 'event' => 'connect',
                                              'direction' => 'USER_INITIATED', 'timestamp' => Time.current.to_i.to_s,
                                              'session' => { 'sdp_type' => 'offer', 'sdp' => OFFER }))
  end

  def terminate(id, direction: 'USER_INITIATED', duration: nil)
    call = { 'id' => id, 'from' => CUSTOMER, 'to' => BUSINESS, 'event' => 'terminate', 'direction' => direction,
             'timestamp' => Time.current.to_i.to_s, 'status' => 'COMPLETED' }
    call['duration'] = duration if duration
    WhatsappCloudEvents.capture(calls_webhook(call))
  end

  # As Meta sends it: in the "calls" field (field: 'messages' is accepted too).
  def call_status(id, status, field: 'calls')
    WhatsappCloudEvents.capture({ 'object' => 'whatsapp_business_account', 'entry' => [{ 'changes' => [{ 'field' => field, 'value' => {
      'metadata' => { 'phone_number_id' => PNID },
      'statuses' => [{ 'id' => id, 'type' => 'call', 'status' => status, 'recipient_id' => CUSTOMER }]
    } }] }] })
  end

  def meta_calls
    FakeMetaWhatsapp.calls.select { |c| c[:path].end_with?("/#{PNID}/calls") }
  end

  def chat_line
    WhatsappMessage.where(instance: @number.instance, kind: 'call').order(:id).last&.body
  end

  test 'an incoming call rings once, the first to answer takes it, and Meta gets pre_accept then accept' do
    events = capture_broadcasts(@stream) { ring('wacid.IN1') }
    assert_equal ['incoming'], events.map { |e| e['event'] }
    ring('wacid.IN1') # Meta resending the same webhook rings nobody twice
    assert_equal 1, WhatsappCall.where(call_id: 'wacid.IN1').count

    call = WhatsappCall.find_by!(call_id: 'wacid.IN1')
    assert_equal ['inbound', 'ringing', CUSTOMER, 'Ali Caller'], [call.direction, call.status, call.phone, call.push_name]

    sign_in @admin
    get '/whatsapp-chats/calls/ringing', headers: JSON_ACCEPT
    assert_equal ['wacid.IN1'], response.parsed_body['calls'].map { |c| c['id'] }

    post '/whatsapp-chats/calls/wacid.IN1/answer', headers: JSON_ACCEPT
    assert_response :success
    assert_equal OFFER, response.parsed_body['sdp']
    assert_equal 'answering', call.reload.status

    sign_in @colleague
    post '/whatsapp-chats/calls/wacid.IN1/answer', headers: JSON_ACCEPT
    assert_response :conflict
    assert_match(/Someone else answered/, response.parsed_body['error'])
    post '/whatsapp-chats/calls/wacid.IN1/accept', params: { sdp: ANSWER }, headers: JSON_ACCEPT, as: :json
    assert_response :conflict

    FakeMetaWhatsapp.answer(%r{/#{PNID}/calls\z}, { 'messaging_product' => 'whatsapp', 'success' => true })
    sign_in @admin
    post '/whatsapp-chats/calls/wacid.IN1/accept', params: { sdp: ANSWER }, headers: JSON_ACCEPT, as: :json
    assert_response :success
    assert_equal %w[pre_accept accept], meta_calls.map { |c| c[:body]['action'] }
    assert(meta_calls.all? { |c| c[:body]['call_id'] == 'wacid.IN1' && c[:body]['session'] == { 'sdp_type' => 'answer', 'sdp' => ANSWER } })
    call.reload
    assert_equal ['answered', @admin.id], [call.status, call.answered_by_user_id]
    assert_nil call.offer_sdp

    terminate('wacid.IN1', duration: 65)
    assert_equal ['ended', 65], call.reload.values_at(:status, :duration)
    assert_equal '📞 Incoming voice call · 1:05', chat_line
  end

  test 'an unanswered call is missed, a declined one stays declined' do
    ring('wacid.MISS')
    terminate('wacid.MISS')
    assert_equal 'missed', WhatsappCall.find_by!(call_id: 'wacid.MISS').status
    assert_equal '📞 Missed voice call', chat_line

    FakeMetaWhatsapp.answer(%r{/#{PNID}/calls\z}, { 'success' => true })
    ring('wacid.NO')
    sign_in @admin
    post '/whatsapp-chats/calls/wacid.NO/reject', headers: JSON_ACCEPT
    assert_response :success
    assert_equal ['reject'], meta_calls.map { |c| c[:body]['action'] }
    terminate('wacid.NO') # Meta's own end afterwards changes nothing
    assert_equal 'rejected', WhatsappCall.find_by!(call_id: 'wacid.NO').status
    assert_equal '📞 Declined voice call', chat_line
    assert_equal 2, WhatsappMessage.where(instance: @number.instance, kind: 'call').count
  end

  test 'calling a customer: permission first, then the offer to Meta and Meta’s answer to the dock' do
    FakeMetaWhatsapp.answer(%r{/#{PNID}/call_permissions\z}, {
      'permission' => { 'status' => 'temporary', 'expiration_time' => 2.days.from_now.to_i },
      'actions' => [{ 'action_name' => 'start_call', 'can_perform_action' => true },
                    { 'action_name' => 'send_call_permission_request', 'can_perform_action' => false }]
    })
    FakeMetaWhatsapp.answer(%r{/#{PNID}/calls\z}, { 'messaging_product' => 'whatsapp', 'calls' => [{ 'id' => 'wacid.OUT1' }] })
    sign_in @admin

    get '/whatsapp-chats/call-permission', params: { jid: "#{CUSTOMER}@s.whatsapp.net" }, headers: JSON_ACCEPT
    assert_response :success
    assert_equal ['temporary', true, false], response.parsed_body['permission'].values_at('status', 'can_call', 'can_request')
    assert_equal CUSTOMER, FakeMetaWhatsapp.calls.last[:query]['user_wa_id']

    post '/whatsapp-chats/calls', params: { jid: "#{CUSTOMER}@s.whatsapp.net", sdp: OFFER, name: 'Ali' },
                                  headers: JSON_ACCEPT, as: :json
    assert_response :success
    connect = meta_calls.last[:body]
    assert_equal ['connect', CUSTOMER, { 'sdp_type' => 'offer', 'sdp' => OFFER }], connect.values_at('action', 'to', 'session')
    call = WhatsappCall.find_by!(call_id: 'wacid.OUT1')
    assert_equal ['outbound', 'calling', @admin.id], [call.direction, call.status, call.started_by_user_id]

    events = capture_broadcasts(@stream) do
      WhatsappCloudEvents.capture(calls_webhook('id' => 'wacid.OUT1', 'from' => BUSINESS, 'to' => CUSTOMER, 'event' => 'connect',
                                                'direction' => 'BUSINESS_INITIATED',
                                                'session' => { 'sdp_type' => 'answer', 'sdp' => ANSWER }))
    end
    assert_equal [%w[answer_sdp] + [ANSWER]], events.map { |e| [e['event'], e['sdp']] }

    events = capture_broadcasts(@stream) { call_status('wacid.OUT1', 'RINGING') }
    assert_equal 'ringing', call.reload.status
    assert_equal %w[ringing], events.map { |e| e['event'] }
    events = capture_broadcasts(@stream) { call_status('wacid.OUT1', 'ACCEPTED') }
    assert_equal 'answered', call.reload.status
    assert_equal %w[answered], events.map { |e| e['event'] }
    terminate('wacid.OUT1', direction: 'BUSINESS_INITIATED', duration: 42)
    assert_equal 'ended', call.reload.status
    assert_equal '📞 Outgoing voice call · 0:42', chat_line
  end

  test 'a declined outgoing call ends as rejected, also when Meta reports it in the messages field' do
    WhatsappCall.create!(company: COMPANY, instance: @number.instance, whatsapp_number_id: @number.id, call_id: 'wacid.OUT2',
                         direction: 'outbound', phone: CUSTOMER, status: 'calling')
    events = capture_broadcasts(@stream) { call_status('wacid.OUT2', 'REJECTED', field: 'messages') }
    assert_equal 'rejected', WhatsappCall.find_by!(call_id: 'wacid.OUT2').status
    assert_equal 'ended', events.first['event']
  end

  test 'a customer who never allowed calls can be asked, inside the 24-hour window' do
    FakeMetaWhatsapp.answer(%r{/#{PNID}/messages\z}, { 'messages' => [{ 'id' => 'wamid.ASK' }], 'contacts' => [{ 'wa_id' => CUSTOMER }] })
    sign_in @admin

    post '/whatsapp-chats/call-permission', params: { jid: "#{CUSTOMER}@s.whatsapp.net" }, headers: JSON_ACCEPT, as: :json
    assert_response :success
    sent = FakeMetaWhatsapp.calls.last[:body]
    assert_equal 'interactive', sent['type']
    assert_equal({ 'name' => 'call_permission_request' }, sent.dig('interactive', 'action'))
    assert WhatsappMessage.exists?(instance: @number.instance, message_id: 'wamid.ASK', from_me: true)
  end

  test 'nonsense instead of an SDP is refused before anything reaches Meta' do
    ring('wacid.BAD')
    sign_in @admin
    post '/whatsapp-chats/calls/wacid.BAD/answer', headers: JSON_ACCEPT
    post '/whatsapp-chats/calls/wacid.BAD/accept', params: { sdp: '<script>' }, headers: JSON_ACCEPT, as: :json
    assert_response :unprocessable_entity
    assert_empty meta_calls
  end
end
