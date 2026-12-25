# frozen_string_literal: true

require 'test_helper'

# What the dock's list, message box and contact panel ask the server for
# (2026-12-21):
#
#   * the chat list carries each chat's last message id and tick, so the list
#     shows the same ✓✓ as the open chat, on one number and in "All numbers";
#   * a group's members (#participants), and a message that @mentions them;
#   * the lead behind a number (#lookup), for the contact panel.
#
# The gateway is FakeEvolution. Not transactional, for the same reason as
# WhatsappNumbersTest: User and UserPermission open their own pools.
class WhatsappTicksAndMentionsTest < ActionDispatch::IntegrationTest
  include Devise::Test::IntegrationHelpers

  self.use_transactional_tests = false

  COMPANY = 'test'
  JSON_ACCEPT = { 'Accept' => 'application/json' }.freeze
  CUSTOMER = '923001230001@s.whatsapp.net'
  THEIRS = '923001230002@s.whatsapp.net'
  GROUP = '120363000000000077@g.us'
  LID = '180055512345678@lid'

  setup do
    Thread.current[:ar_connection_key] = :test
    FakeEvolution.start!
    EvolutionApi.forget_instances
    @admin = User.create!(name: 'Wa Admin', email: "wa-tm-#{SecureRandom.hex(3)}@example.com",
                          password: 'secret-pass-1', roles: [:super_admin], company_type: 'testing')
    @seller = User.create!(name: 'Wa Seller', email: "wa-tm-s-#{SecureRandom.hex(3)}@example.com",
                           password: 'secret-pass-1', roles: [:admin], company_type: 'testing', created_by_id: @admin.id)
    UserPermission.where(user_id: [@admin.id, @seller.id]).update_all(can_accessed: true, is_hidden: false)
    @number = WhatsappNumber.for_company(COMPANY).first
    FakeEvolution.link(@number.instance, phone: '923001112222')
    forget_cache
  end

  teardown do
    FakeEvolution.stop!
    forget_cache if @number
    WhatsappNumber.where(company: COMPANY).delete_all
    conn = ActiveRecord::Base.connection
    written = (conn.tables - %w[schema_migrations ar_internal_metadata whatsapp_numbers]).select do |table|
      conn.select_value("SELECT 1 FROM #{conn.quote_table_name(table)} LIMIT 1")
    end
    conn.disable_referential_integrity do
      written.each { |table| conn.execute("DELETE FROM #{conn.quote_table_name(table)}") }
    end
  end

  # Only this test's own entries: the test cache is tmp/cache itself.
  def forget_cache
    WhatsappCache.store.delete("whatsapp-participants/#{@number.instance}/#{GROUP}")
    WhatsappCache.store.delete("whatsapp-lid/#{@number.instance}/#{LID}")
  end

  def chat(jid, id:, from_me:, status:)
    { 'remoteJid' => jid, 'updatedAt' => Time.current.iso8601,
      'lastMessage' => { 'key' => { 'id' => id, 'remoteJid' => jid, 'fromMe' => from_me }, 'status' => status,
                         'messageType' => 'conversation', 'message' => { 'conversation' => 'Hi' },
                         'messageTimestamp' => Time.current.to_i } }
  end

  test 'the chat list has our last message’s tick, on one number and in all numbers' do
    second = WhatsappNumber.create!(company: COMPANY, label: 'Second', instance: "mocpos-test-#{SecureRandom.hex(3)}")
    FakeEvolution.link(second.instance, phone: '923001113333')
    FakeEvolution.chats[@number.instance] << chat(CUSTOMER, id: 'OURS1', from_me: true, status: 'DELIVERY_ACK')
    FakeEvolution.chats[@number.instance] << chat(THEIRS, id: 'THEIRS1', from_me: false, status: 'READ')
    sign_in @admin

    [nil, 'all'].each do |pick|
      get '/whatsapp-chats', params: { wa_number: pick }.compact, headers: JSON_ACCEPT
      assert_response :success
      ticks = response.parsed_body['chats'].to_h { |c| [c['jid'], c.values_at('last_id', 'status')] }
      assert_equal({ CUSTOMER => %w[OURS1 delivered], THEIRS => ['THEIRS1', nil] }, ticks, "wa_number=#{pick.inspect}")
    end
  end

  test 'a group’s members are named, admins first, without our own number' do
    FakeEvolution.participants[GROUP] = [
      { 'id' => '923009990001@s.whatsapp.net', 'name' => 'Zara' },
      { 'id' => LID, 'phoneNumber' => '923009990002@s.whatsapp.net', 'admin' => 'superadmin' },
      { 'id' => '190000000000001@lid', 'name' => 'Hidden Ali' },
      { 'id' => '923001112222@s.whatsapp.net', 'admin' => 'admin' }
    ]
    sign_in @admin
    get '/whatsapp-chats/participants', params: { jid: GROUP }, headers: JSON_ACCEPT

    assert_response :success
    list = response.parsed_body['participants']
    assert_equal [[LID, '923009990002', '+923009990002', true],
                  ['923009990001@s.whatsapp.net', '923009990001', '+923009990001', false],
                  ['190000000000001@lid', nil, '~Hidden Ali', false]],
                 list.map { |p| p.values_at('jid', 'phone', 'name', 'admin') }
    # The thread names this member's mentions by the number learnt here.
    assert_equal '923009990002', WhatsappCache.store.read("whatsapp-lid/#{@number.instance}/#{LID}")
  end

  test 'members are for groups, and for the whole inbox only' do
    sign_in @admin
    get '/whatsapp-chats/participants', params: { jid: CUSTOMER }, headers: JSON_ACCEPT
    assert_response :unprocessable_entity
    sign_out @admin

    sign_in @seller
    get '/whatsapp-chats/participants', params: { jid: GROUP }, headers: JSON_ACCEPT
    assert_response :forbidden
  end

  test 'a group message mentions the members its text still names' do
    sign_in @admin
    post '/whatsapp-chats/messages', as: :json, headers: JSON_ACCEPT,
                                     params: { jid: GROUP, text: "@#{LID.split('@').first} please check",
                                               mentions: [LID, '923009990001@s.whatsapp.net', 'not a jid'] }
    assert_response :success
    assert_equal [LID], FakeEvolution.sent_texts.last['mentioned']
  end

  test 'a message to a person mentions nobody' do
    sign_in @admin
    post '/whatsapp-chats/messages', as: :json, headers: JSON_ACCEPT,
                                     params: { jid: CUSTOMER, text: '@923009990001 hi', mentions: ['923009990001@s.whatsapp.net'] }
    assert_response :success
    assert_not FakeEvolution.sent_texts.last.key?('mentioned')
  end

  test 'lookup names the lead with that number' do
    lead = Lead.create!(name: 'Panel Lead', assigned_to_id: @admin.id)
    Contact.create!(contactable: lead, mobile: '0300-1230001')
    sign_in @admin

    get '/whatsapp-chats/lookup', params: { number: '923001230001' }, headers: JSON_ACCEPT
    assert_response :success
    assert_equal [lead.id, 'Panel Lead'], response.parsed_body['lead'].values_at('id', 'name')
    assert_match lead.id.to_s, response.parsed_body['lead']['url']

    get '/whatsapp-chats/lookup', params: { number: '923001239999' }, headers: JSON_ACCEPT
    assert_nil response.parsed_body['lead']
  end
end
