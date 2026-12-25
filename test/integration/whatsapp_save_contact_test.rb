# frozen_string_literal: true

require 'test_helper'
require 'minitest/mock'

# "Save contact" in the chat dock (WhatsappChatsController#save_contact): the
# name is kept for the company (WhatsappContact) and wins in the chat list,
# its search and a group's members, without making the number a lead; with
# "Also save it in the phone's contacts" it goes to the gateway's add-on too
# (WhatsappPhoneContacts, stubbed here), and the CRM's copy stands when that
# fails. FakeEvolution; not transactional, as WhatsappSavedNamesTest.
class WhatsappSaveContactTest < ActionDispatch::IntegrationTest
  include Devise::Test::IntegrationHelpers

  self.use_transactional_tests = false

  PHONE = '923001230009'
  JID = "#{PHONE}@s.whatsapp.net"
  GROUP = '120363000000000001@g.us'
  JSON_ACCEPT = { 'Accept' => 'application/json' }.freeze

  setup do
    Thread.current[:ar_connection_key] = :test
    @saved_env = ENV.to_h.slice('EVOLUTION_CONTACTS_URL')
    FakeEvolution.start!
    EvolutionApi.forget_instances
    @admin = User.create!(name: 'Wa Admin', email: "wa-sc-#{SecureRandom.hex(3)}@example.com",
                          password: 'secret-pass-1', roles: [:super_admin], company_type: 'testing')
    UserPermission.where(user_id: @admin.id).update_all(can_accessed: true, is_hidden: false)
    @number = WhatsappNumber.for_company('test').first
    FakeEvolution.link(@number.instance, phone: '923001112222')
    last = { 'key' => { 'id' => 'C1', 'remoteJid' => JID, 'fromMe' => false }, 'pushName' => 'cool_boy_77',
             'messageType' => 'conversation', 'message' => { 'conversation' => 'hi' }, 'messageTimestamp' => Time.current.to_i }
    FakeEvolution.chats[@number.instance] << { 'remoteJid' => JID, 'pushName' => 'cool_boy_77', 'lastMessage' => last }
    sign_in @admin
  end

  teardown do
    FakeEvolution.stop!
    ENV.delete('EVOLUTION_CONTACTS_URL')
    @saved_env.each { |k, v| ENV[k] = v }
    WhatsappContact.where(company: 'test').delete_all
    WhatsappNumber.where(company: 'test').delete_all
    conn = ActiveRecord::Base.connection
    written = (conn.tables - %w[schema_migrations ar_internal_metadata whatsapp_numbers]).select do |table|
      conn.select_value("SELECT 1 FROM #{conn.quote_table_name(table)} LIMIT 1")
    end
    conn.disable_referential_integrity { written.each { |t| conn.execute("DELETE FROM #{conn.quote_table_name(t)}") } }
  end

  def save_contact(**body)
    post '/whatsapp-chats/contact', params: { phone: PHONE, name: 'Ali Raza (Plot 12)' }.merge(body).to_json,
                                    headers: JSON_ACCEPT.merge('Content-Type' => 'application/json')
  end

  def listed
    get '/whatsapp-chats', headers: JSON_ACCEPT
    response.parsed_body['chats'].find { |c| c['phone'] == PHONE }
  end

  test 'a saved contact names the chat everywhere but does not make it a lead' do
    assert_equal ['+923001230009', false], listed.values_at('name', 'contact')

    save_contact
    assert_response :success
    assert_equal ['Ali Raza (Plot 12)', false, nil], response.parsed_body.values_at('name', 'phone_saved', 'phone_error')
    assert_equal 'Saved “Ali Raza (Plot 12)” in the CRM.', response.parsed_body['message']
    row = WhatsappContact.find_by(company: 'test', phone: PHONE)
    assert_equal [@admin.id, '3001230009'], [row.saved_by_user_id, row.tail]

    chat = listed
    assert_equal ['Ali Raza (Plot 12)', 'cool_boy_77', true, false], chat.values_at('name', 'push_name', 'contact', 'crm')

    get '/whatsapp-chats/search', params: { q: 'plot 12' }, headers: JSON_ACCEPT
    assert_equal ['Ali Raza (Plot 12)'], response.parsed_body['chats'].map { |c| c['name'] }

    FakeEvolution.participants[GROUP] = [{ 'id' => '180055512345678@lid', 'phoneNumber' => JID, 'name' => 'cool_boy_77' }]
    get '/whatsapp-chats/participants', params: { jid: GROUP }, headers: JSON_ACCEPT
    assert_equal ['Ali Raza (Plot 12)'], response.parsed_body['participants'].map { |p| p['name'] }

    save_contact(name: '  Ali   Raza  ')
    assert_equal 'Ali Raza', listed['name'], 'saving again renames it'
    assert_equal 1, WhatsappContact.where(company: 'test').count
  end

  test 'also on the phone: the gateway add-on is asked, and the time kept' do
    ENV['EVOLUTION_CONTACTS_URL'] = 'http://contacts.test'
    get '/whatsapp-chats', headers: JSON_ACCEPT
    assert response.parsed_body['phone_contacts'], 'the dock is told it can offer it'

    asked = []
    WhatsappPhoneContacts.stub(:save!, ->(number, phone:, name:) { asked << [number.instance, phone, name] }) do
      save_contact(to_phone: true)
    end
    assert_response :success
    assert_equal [true, nil], response.parsed_body.values_at('phone_saved', 'phone_error')
    assert_equal 'Saved “Ali Raza (Plot 12)” in the CRM and on the phone.', response.parsed_body['message']
    assert_equal [[@number.instance, PHONE, 'Ali Raza (Plot 12)']], asked
    assert WhatsappContact.find_by(company: 'test', phone: PHONE).saved_on?(@number.instance)
  end

  test 'when the phone cannot be reached the contact is still saved in the CRM' do
    ENV['EVOLUTION_CONTACTS_URL'] = 'http://contacts.test'
    failing = ->(*_args, **_opts) { raise WhatsappPhoneContacts::Error, 'The phone of “Main number” is not connected to WhatsApp right now.' }
    WhatsappPhoneContacts.stub(:save!, failing) { save_contact(to_phone: true) }

    assert_response :success
    assert_equal [false, 'The phone of “Main number” is not connected to WhatsApp right now.'],
                 response.parsed_body.values_at('phone_saved', 'phone_error')
    row = WhatsappContact.find_by(company: 'test', phone: PHONE)
    assert_equal ['Ali Raza (Plot 12)', 'The phone of “Main number” is not connected to WhatsApp right now.'], [row.name, row.phone_error]
    assert_equal 'Ali Raza (Plot 12)', listed['name']
  end

  test 'without the add-on the phone is not offered, and a request for it only saves in the CRM' do
    get '/whatsapp-chats', headers: JSON_ACCEPT
    refute response.parsed_body['phone_contacts']
    save_contact(to_phone: true)
    assert_equal [false, 'Saving to the phone is not set up on this server.'], response.parsed_body.values_at('phone_saved', 'phone_error')
  end

  test 'a name and a full number are needed' do
    save_contact(name: '   ')
    assert_response :unprocessable_entity
    assert_match(/Name can.t be blank/, response.parsed_body['error'])

    save_contact(phone: '12345')
    assert_response :unprocessable_entity
    assert_equal 'This chat has no phone number to save.', response.parsed_body['error']
    assert_empty WhatsappContact.where(company: 'test')
  end

  test 'someone with only their own leads’ chats cannot save contacts' do
    agent = User.create!(name: 'Agent', email: "wa-sc-agent-#{SecureRandom.hex(3)}@example.com",
                         password: 'secret-pass-1', roles: [:salesman], company_type: 'testing')
    UserPermission.where(user_id: agent.id).update_all(can_accessed: true, is_hidden: false)
    sign_in agent
    save_contact
    assert_response :forbidden
    assert_empty WhatsappContact.where(company: 'test')
  end
end
