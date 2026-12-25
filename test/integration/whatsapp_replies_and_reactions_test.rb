# frozen_string_literal: true

require 'test_helper'

# Replying to a message and reacting to one from the dock
# (WhatsappChatsController#create quote:, #react). The gateway is
# FakeEvolution. Not transactional, as WhatsappTeamAndMergedTest.
class WhatsappRepliesAndReactionsTest < ActionDispatch::IntegrationTest
  include Devise::Test::IntegrationHelpers

  self.use_transactional_tests = false

  COMPANY = 'test'
  JSON_HEADERS = { 'Accept' => 'application/json', 'Content-Type' => 'application/json' }.freeze

  setup do
    Thread.current[:ar_connection_key] = :test
    FakeEvolution.start!
    EvolutionApi.forget_instances
    @admin = User.create!(name: 'Wa Admin', email: "wa-rr-#{SecureRandom.hex(3)}@example.com",
                          password: 'secret-pass-1', roles: [:super_admin], company_type: 'testing')
    UserPermission.where(user_id: @admin.id).update_all(can_accessed: true, is_hidden: false)
    @number = WhatsappNumber.for_company(COMPANY).first
    FakeEvolution.link(@number.instance, phone: '923001112222')
    @jid = "92300#{rand(1_000_000..9_999_999)}@s.whatsapp.net"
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

  test 'a reply is sent quoting the message, with its text so Evolution need not look it up' do
    post '/whatsapp-chats/messages', params: { jid: @jid, text: 'Rs 5 lakh',
                                               quote: { id: 'ABCDEF123456', from_me: false, participant: '277001@lid', text: 'price?' } }.to_json,
                                     headers: JSON_HEADERS
    assert_response :success
    sent = FakeEvolution.sent_texts.last
    assert_equal({ 'id' => 'ABCDEF123456', 'fromMe' => false, 'remoteJid' => @jid }, sent.dig('quoted', 'key'),
                 'no participant outside a group')
    assert_equal 'price?', sent.dig('quoted', 'message', 'conversation')
  end

  def pdf_upload
    Rack::Test::UploadedFile.new(StringIO.new("%PDF-1.4\n%%EOF"), 'application/pdf', true, original_filename: 'invoice.pdf')
  end

  test 'a reply with a PDF is sent quoting the message; a PDF alone quotes nothing' do
    group = '120363000000000001@g.us'
    post '/whatsapp-chats/media', params: { jid: group, text: 'the bill', file: pdf_upload,
                                            quote: { id: 'ABCDEF123456', from_me: 'false', participant: '277001@lid', text: 'bill?' } },
                                  headers: { 'Accept' => 'application/json' }
    assert_response :success
    sent = FakeEvolution.media_sent.last
    assert_equal ['document', 'invoice.pdf', 'the bill'], sent.values_at('mediatype', 'fileName', 'caption')
    assert_equal({ 'key' => { 'id' => 'ABCDEF123456', 'fromMe' => false, 'participant' => '277001@lid', 'remoteJid' => group },
                   'message' => { 'conversation' => 'bill?' } }, sent['quoted'])

    post '/whatsapp-chats/media', params: { jid: @jid, file: pdf_upload }, headers: { 'Accept' => 'application/json' }
    assert_response :success
    assert_not FakeEvolution.media_sent.last.key?('quoted')
  end

  test 'a plain message has no quote, and a bad quote id is ignored' do
    post '/whatsapp-chats/messages', params: { jid: @jid, text: 'hi', quote: { id: '<x>' } }.to_json, headers: JSON_HEADERS
    assert_response :success
    assert_nil FakeEvolution.sent_texts.last['quoted']
  end

  test 'a reaction goes to the message in its group, naming its sender' do
    group = '120363000000000001@g.us'
    post '/whatsapp-chats/reaction', params: { jid: group, id: 'ABCDEF123456', from_me: false,
                                               participant: '277001@lid', emoji: '👍' }.to_json, headers: JSON_HEADERS
    assert_response :success
    assert_equal({ 'key' => { 'id' => 'ABCDEF123456', 'fromMe' => false, 'participant' => '277001@lid', 'remoteJid' => group },
                   'reaction' => '👍' }, FakeEvolution.reactions_sent.last)
  end

  test 'words are not a reaction' do
    post '/whatsapp-chats/reaction', params: { jid: @jid, id: 'ABCDEF123456', emoji: 'hello' }.to_json, headers: JSON_HEADERS
    assert_response :unprocessable_entity
    assert_empty FakeEvolution.reactions_sent
  end
end
