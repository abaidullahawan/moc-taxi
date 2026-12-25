# frozen_string_literal: true

require 'test_helper'

# Editing and deleting our own messages from the dock (WhatsappChatsController
# #edit, #unsend) and searching every chat, not only the latest ones
# (#search). The gateway is FakeEvolution. Not transactional, as
# WhatsappRepliesAndReactionsTest.
class WhatsappEditDeleteSearchTest < ActionDispatch::IntegrationTest
  include Devise::Test::IntegrationHelpers

  self.use_transactional_tests = false

  COMPANY = 'test'
  JSON_HEADERS = { 'Accept' => 'application/json', 'Content-Type' => 'application/json' }.freeze

  setup do
    Thread.current[:ar_connection_key] = :test
    FakeEvolution.start!
    EvolutionApi.forget_instances
    @admin = User.create!(name: 'Wa Admin', email: "wa-eds-#{SecureRandom.hex(3)}@example.com",
                          password: 'secret-pass-1', roles: [:super_admin], company_type: 'testing')
    UserPermission.where(user_id: @admin.id).update_all(can_accessed: true, is_hidden: false)
    @number = WhatsappNumber.for_company(COMPANY).first
    FakeEvolution.link(@number.instance, phone: '923001112222')
    WhatsappCache.store.delete("#{WhatsappChatList.key(@number.instance)}/every")
    @phone = "92300#{rand(1_000_000..9_999_999)}"
    @jid = "#{@phone}@s.whatsapp.net"
    sign_in @admin
  end

  teardown do
    FakeEvolution.stop!
    WhatsappMessage.where(company: COMPANY).delete_all
    WhatsappNumber.where(company: COMPANY).delete_all
    conn = ActiveRecord::Base.connection
    written = (conn.tables - %w[schema_migrations ar_internal_metadata whatsapp_numbers]).select do |table|
      conn.select_value("SELECT 1 FROM #{conn.quote_table_name(table)} LIMIT 1")
    end
    conn.disable_referential_integrity do
      written.each { |table| conn.execute("DELETE FROM #{conn.quote_table_name(table)}") }
    end
  end

  def own_message(sent_at:, from_me: true, text: 'Rs 5 lakh')
    id = "MSG#{SecureRandom.hex(6).upcase}"
    FakeEvolution.add_message(@number.instance, @jid, text: text, at: sent_at, from_me: from_me, id: id)
    get '/whatsapp-chats/messages', params: { jid: @jid }, headers: { 'Accept' => 'application/json' } # saves the copy
    assert_response :success
    id
  end

  def thread
    get '/whatsapp-chats/messages', params: { jid: @jid }, headers: { 'Accept' => 'application/json' }
    response.parsed_body['messages']
  end

  # ── edit ───────────────────────────────────────────────────────────────
  test 'an edit goes to Evolution, and the thread keeps the new text in its place' do
    first = own_message(sent_at: 5.minutes.ago)
    FakeEvolution.add_message(@number.instance, @jid, text: 'ok', at: 2.minutes.ago)

    post '/whatsapp-chats/edit', params: { jid: @jid, id: first, text: 'Rs 4.5 lakh' }.to_json, headers: JSON_HEADERS
    assert_response :success
    assert_equal({ 'id' => first, 'fromMe' => true, 'remoteJid' => @jid }, FakeEvolution.edits_sent.last['key'])
    assert_equal 'Rs 4.5 lakh', FakeEvolution.edits_sent.last['text']

    msgs = thread
    edited = msgs.find { |m| m['id'] == first }
    assert_equal 'Rs 4.5 lakh', edited['text']
    assert edited['edited']
    assert_equal first, msgs.first['id'], 'still before the reply that came after it'
    assert_equal 'Rs 4.5 lakh', WhatsappMessage.find_by(message_id: first).body
  end

  test 'an edit after 15 minutes is refused, as WhatsApp would ignore it' do
    id = own_message(sent_at: 20.minutes.ago)
    post '/whatsapp-chats/edit', params: { jid: @jid, id: id, text: 'too late' }.to_json, headers: JSON_HEADERS
    assert_response :unprocessable_entity
    assert_empty FakeEvolution.edits_sent
  end

  test "someone else's message cannot be edited or deleted" do
    id = own_message(sent_at: 1.minute.ago, from_me: false)
    post '/whatsapp-chats/edit', params: { jid: @jid, id: id, text: 'not mine' }.to_json, headers: JSON_HEADERS
    assert_response :forbidden
    post '/whatsapp-chats/unsend', params: { jid: @jid, id: id }.to_json, headers: JSON_HEADERS
    assert_response :forbidden
    assert_empty FakeEvolution.edits_sent
    assert_empty FakeEvolution.deletes_sent
  end

  test 'a blank edit is refused' do
    id = own_message(sent_at: 1.minute.ago)
    post '/whatsapp-chats/edit', params: { jid: @jid, id: id, text: '  ' }.to_json, headers: JSON_HEADERS
    assert_response :unprocessable_entity
  end

  # ── delete for everyone ────────────────────────────────────────────────
  test 'a delete goes to Evolution, and the thread marks the message deleted' do
    id = own_message(sent_at: 3.hours.ago)
    post '/whatsapp-chats/unsend', params: { jid: @jid, id: id }.to_json, headers: JSON_HEADERS
    assert_response :success
    assert_equal({ 'id' => id, 'fromMe' => true, 'remoteJid' => @jid }, FakeEvolution.deletes_sent.last)
    assert thread.find { |m| m['id'] == id }['deleted']
  end

  test 'a message older than about two days cannot be deleted for everyone' do
    id = own_message(sent_at: 3.days.ago)
    post '/whatsapp-chats/unsend', params: { jid: @jid, id: id }.to_json, headers: JSON_HEADERS
    assert_response :unprocessable_entity
    assert_empty FakeEvolution.deletes_sent
  end

  # ── search ─────────────────────────────────────────────────────────────
  def search(term)
    get '/whatsapp-chats/search', params: { q: term }, headers: { 'Accept' => 'application/json' }
    assert_response :success
    response.parsed_body['chats']
  end

  test 'search finds a chat the latest list does not hold, by name or number' do
    old = "92311#{rand(1_000_000..9_999_999)}"
    FakeEvolution.chats[@number.instance].concat(
      (1..70).map { |i| "92322#{format('%07d', i)}@s.whatsapp.net" } +
      [{ 'remoteJid' => "#{old}@s.whatsapp.net", 'pushName' => 'Bilal Traders' }]
    )
    get '/whatsapp-chats', headers: { 'Accept' => 'application/json' }
    assert_not(response.parsed_body['chats'].any? { |c| c['phone'] == old }, 'only the latest 60 are listed')

    assert_equal [old], search('bilal').map { |c| c['phone'] }
    assert_equal [old], search("0#{old.delete_prefix('92')}").map { |c| c['phone'] }, 'a local number finds it too'
    assert_empty search('nobody here')
  end

  test "search finds a chat by its lead's name" do
    lead = Lead.create!(name: 'Kamran Estate Buyer')
    Contact.create!(contactable: lead, mobile: "0#{@phone.delete_prefix('92')}")
    FakeEvolution.chats[@number.instance] << @jid
    found = search('kamran')
    assert_equal [@phone], found.map { |c| c['phone'] }
    assert_equal 'Kamran Estate Buyer', found.first['name']
  end

  test 'a term of one letter is not searched' do
    assert_empty search('a')
  end
end
