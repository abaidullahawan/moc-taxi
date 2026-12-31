# frozen_string_literal: true

require 'test_helper'
require 'minitest/mock'

# "Get older messages from the phone" at the top of a chat
# (WhatsappOlderMessages): the oldest message the gateway holds is what the
# phone is asked to go back from. FakeEvolution, and the add-on stubbed; not
# transactional, as WhatsappSaveContactTest.
class WhatsappOlderMessagesTest < ActionDispatch::IntegrationTest
  include Devise::Test::IntegrationHelpers

  self.use_transactional_tests = false

  PHONE = '923001230009'
  JID = "#{PHONE}@s.whatsapp.net"
  JSON_ACCEPT = { 'Accept' => 'application/json' }.freeze

  setup do
    Thread.current[:ar_connection_key] = :test
    @saved_env = ENV.to_h.slice('EVOLUTION_CONTACTS_URL')
    FakeEvolution.start!
    EvolutionApi.forget_instances
    ENV['EVOLUTION_CONTACTS_URL'] = 'http://contacts.test'
    sign_in user(:super_admin)
    @number = WhatsappNumber.for_company('test').first
    FakeEvolution.link(@number.instance, phone: '923001112222')
  end

  teardown do
    FakeEvolution.stop!
    ENV.delete('EVOLUTION_CONTACTS_URL')
    @saved_env.each { |k, v| ENV[k] = v }
    WhatsappNumber.where(company: 'test').delete_all
    conn = ActiveRecord::Base.connection
    written = (conn.tables - %w[schema_migrations ar_internal_metadata whatsapp_numbers]).select do |table|
      conn.select_value("SELECT 1 FROM #{conn.quote_table_name(table)} LIMIT 1")
    end
    conn.disable_referential_integrity { written.each { |t| conn.execute("DELETE FROM #{conn.quote_table_name(t)}") } }
  end

  def user(role)
    User.create!(name: 'Wa User', email: "wa-om-#{SecureRandom.hex(3)}@example.com", password: 'secret-pass-1',
                 roles: [role], company_type: 'testing').tap do |u|
      UserPermission.where(user_id: u.id).update_all(can_accessed: true, is_hidden: false)
    end
  end

  def add(count, before: 0)
    count.times { |i| FakeEvolution.add_message(@number.instance, JID, id: "M#{before + i}", text: "m#{before + i}", at: (before + i + 1).hours.ago) }
  end

  def ask(page)
    asked = []
    WhatsappPhoneHistory.stub(:ask!, ->(number, message, alt: nil) { asked << [number.id, message.dig('key', 'id'), alt].compact && 'REQ1' }) do
      post '/whatsapp-chats/older', params: { jid: JID, page: page }, headers: JSON_ACCEPT
    end
    asked
  end

  test 'goes back from the oldest message held, and the last page then has room for the new ones' do
    add(45)
    get '/whatsapp-chats/messages', params: { jid: JID, page: 2 }, headers: JSON_ACCEPT
    assert_equal [5, false, true], [response.parsed_body['messages'].size, *response.parsed_body.values_at('more', 'phone_history')]

    assert_equal [[@number.id, 'M44']], ask(2)
    assert_equal({ 'request' => 'REQ1' }, response.parsed_body)

    WhatsappPhoneHistory.stub(:answer, { state: 'arrived', messages: 50, more: true }) do
      get '/whatsapp-chats/older', params: { jid: JID, request: 'REQ1' }, headers: JSON_ACCEPT
    end
    assert_equal({ 'state' => 'arrived', 'messages' => 50, 'more' => true }, response.parsed_body)

    add(50, before: 45)
    get '/whatsapp-chats/messages', params: { jid: JID, page: 2 }, headers: JSON_ACCEPT
    assert_equal [40, true], [response.parsed_body['messages'].size, response.parsed_body['more']]
  end

  test 'an empty last page goes back from the full one before it; an empty chat from nothing' do
    assert_empty ask(1)
    assert_response :unprocessable_entity
    add(40)
    assert_equal [[@number.id, 'M39']], ask(2)
  end

  test 'the chat’s other address goes along, for a phone that knows it by that one' do
    add(1)
    asked = []
    WhatsappPhoneHistory.stub(:ask!, ->(_number, _message, alt: nil) { asked << alt && 'REQ1' }) do
      post '/whatsapp-chats/older', params: { jid: JID, alt: ['180055512345678@lid'] }, headers: JSON_ACCEPT
    end
    assert_equal ['180055512345678@lid'], asked
  end

  test 'a refusal is shown, and without the add-on it is not offered' do
    add(1)
    WhatsappPhoneHistory.stub(:ask!, ->(*, **) { raise WhatsappPhoneHistory::Error, 'The phone is off.' }) do
      post '/whatsapp-chats/older', params: { jid: JID }, headers: JSON_ACCEPT
    end
    assert_response :service_unavailable
    assert_equal 'The phone is off.', response.parsed_body['error']

    ENV.delete('EVOLUTION_CONTACTS_URL')
    get '/whatsapp-chats/messages', params: { jid: JID }, headers: JSON_ACCEPT
    refute response.parsed_body['phone_history']
  end

  test 'only for whoever may read the chat' do
    add(1)
    sign_in user(:salesman)
    assert_empty ask(1)
    assert_response :forbidden
    get '/whatsapp-chats/older', params: { jid: JID, request: 'REQ1' }, headers: JSON_ACCEPT
    assert_response :forbidden
  end
end
