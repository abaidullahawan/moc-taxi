# frozen_string_literal: true

require 'test_helper'

# A name saved in the linked phone, from the gateway's webhook to the chat
# list, its search and a group's members (WhatsappPhonebook). FakeEvolution;
# not transactional, as WhatsappArchiveAndGroupsTest.
class WhatsappSavedNamesTest < ActionDispatch::IntegrationTest
  include Devise::Test::IntegrationHelpers

  self.use_transactional_tests = false

  JID = '923001230001@s.whatsapp.net'
  GROUP = '120363000000000001@g.us'
  JSON_ACCEPT = { 'Accept' => 'application/json' }.freeze

  setup do
    Thread.current[:ar_connection_key] = :test
    FakeEvolution.start!
    EvolutionApi.forget_instances
    @admin = User.create!(name: 'Wa Admin', email: "wa-sn-#{SecureRandom.hex(3)}@example.com",
                          password: 'secret-pass-1', roles: [:super_admin], company_type: 'testing')
    UserPermission.where(user_id: @admin.id).update_all(can_accessed: true, is_hidden: false)
    @number = WhatsappNumber.for_company('test').first
    FakeEvolution.link(@number.instance, phone: '923001112222')
    WhatsappPhonebook.forget(@number.instance)
    last = { 'key' => { 'id' => 'A1', 'remoteJid' => JID, 'fromMe' => false }, 'pushName' => 'cool_boy_77',
             'messageType' => 'conversation', 'message' => { 'conversation' => 'hi' }, 'messageTimestamp' => Time.current.to_i }
    FakeEvolution.chats[@number.instance] << { 'remoteJid' => JID, 'pushName' => 'cool_boy_77', 'lastMessage' => last }
    sign_in @admin
  end

  teardown do
    WhatsappPhonebook.forget(@number.instance) if @number
    FakeEvolution.stop!
    WhatsappNumber.where(company: 'test').delete_all
    conn = ActiveRecord::Base.connection
    written = (conn.tables - %w[schema_migrations ar_internal_metadata whatsapp_numbers]).select do |table|
      conn.select_value("SELECT 1 FROM #{conn.quote_table_name(table)} LIMIT 1")
    end
    conn.disable_referential_integrity { written.each { |t| conn.execute("DELETE FROM #{conn.quote_table_name(t)}") } }
  end

  def saved_on_phone(name)
    post '/whatsapp-events', params: { event: 'contacts.upsert', instance: @number.instance,
                                       data: [{ remoteJid: JID, pushName: name }] }.to_json,
                             headers: { 'Content-Type' => 'application/json', WhatsappLive::HEADER => WhatsappLive.token(@number.instance) }
    assert_response :no_content
  end

  test 'the list and its search use the name saved on the phone' do
    get '/whatsapp-chats', headers: JSON_ACCEPT
    assert_equal ['+923001230001', 'cool_boy_77'], response.parsed_body['chats'].first.values_at('name', 'push_name')

    saved_on_phone('Ali Plumber')
    get '/whatsapp-chats', headers: JSON_ACCEPT
    assert_equal ['Ali Plumber', 'cool_boy_77'], response.parsed_body['chats'].first.values_at('name', 'push_name')

    get '/whatsapp-chats/search', params: { q: 'plumb' }, headers: JSON_ACCEPT
    assert_equal ['Ali Plumber'], response.parsed_body['chats'].map { |c| c['name'] }
  end

  test 'a group’s members are listed by the saved name' do
    saved_on_phone('Ali Plumber')
    FakeEvolution.participants[GROUP] = [{ 'id' => '180055512345678@lid', 'phoneNumber' => JID, 'name' => 'cool_boy_77' }]
    get '/whatsapp-chats/participants', params: { jid: GROUP }, headers: JSON_ACCEPT

    assert_equal ['Ali Plumber'], response.parsed_body['participants'].map { |p| p['name'] }
  end

  test 'unlinking forgets the phone’s names' do
    saved_on_phone('Ali Plumber')
    @number.gateway.logout

    assert_empty WhatsappPhonebook.names(@number.instance)
  end
end
