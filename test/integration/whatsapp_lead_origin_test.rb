# frozen_string_literal: true

require 'test_helper'

# A lead's chat lives on the company number the customer wrote to
# (WhatsappNumber.came_in_on): the lead page names it ("Came in on") and
# replies from it by default, and the chat dock opened from a lead's row reads
# and answers the chat there (#lookup, #lead_origin_number) -- even for an
# agent whose own number is another one. The gateway is FakeEvolution.
#
# Not transactional, for the same reason as WhatsappNumbersTest.
class WhatsappLeadOriginTest < ActionDispatch::IntegrationTest
  include Devise::Test::IntegrationHelpers

  self.use_transactional_tests = false

  COMPANY = 'test'
  JSON_ACCEPT = { 'Accept' => 'application/json' }.freeze
  PHONE = '966500292704'
  JID = "#{PHONE}@s.whatsapp.net".freeze

  setup do
    Thread.current[:ar_connection_key] = :test
    FakeEvolution.start!
    EvolutionApi.forget_instances
    @admin = create_user(:super_admin, 'Wa Admin')
    @agent = create_user(:salesman, 'Agent Ali', created_by: @admin)

    @primary = WhatsappNumber.for_company(COMPANY).first
    @sales = WhatsappNumber.create!(company: COMPANY, label: 'Sales', instance: WhatsappNumber.new_instance_name(COMPANY))
    @primary.update!(user_ids: [@agent.id]) # the agent's own number is not the one the lead wrote to
    FakeEvolution.link(@primary.instance, phone: '923001112222')
    FakeEvolution.link(@sales.instance, phone: '923003334444')

    @lead = Lead.create!(name: 'Rizwan Bashir', assigned_to_id: @agent.id)
    Contact.create!(contactable: @lead, mobile: "+#{PHONE}")
    # Saved by the webhook when the customer wrote to Sales.
    save_incoming(@sales, 'Is the flat available?', 2.hours.ago)
    FakeEvolution.add_message(@sales.instance, JID, text: 'Is the flat available?', at: 2.hours.ago)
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

  def create_user(role, name, created_by: nil)
    user = User.create!(name: name, email: "#{role}-#{SecureRandom.hex(3)}@example.com", password: 'secret-pass-1',
                        roles: [role], company_type: 'testing', created_by_id: created_by&.id)
    UserPermission.where(user_id: user.id).update_all(can_accessed: true, is_hidden: false)
    user
  end

  def save_incoming(number, text, at, phone: PHONE)
    WhatsappMessage.create!(company: COMPANY, whatsapp_number_id: number.id, instance: number.instance,
                            message_id: SecureRandom.hex(8), remote_jid: "#{phone}@s.whatsapp.net", phone: phone,
                            from_me: false, body: text, sent_at: at)
  end

  test 'came_in_on is the number of the first saved incoming message, ignoring broken timestamps' do
    save_incoming(@primary, 'Later, to the main number', 1.hour.ago)
    save_incoming(@primary, 'Replayed with a 1970 timestamp', Time.zone.at(179))

    assert_equal @sales, WhatsappNumber.came_in_on(COMPANY, [PHONE])
    assert_nil WhatsappNumber.came_in_on(COMPANY, ['923009999999'])
    assert_nil WhatsappNumber.came_in_on(COMPANY, [])
  end

  test 'lookup says the number is in the CRM and which number it wrote to' do
    sign_in @admin
    get '/whatsapp-chats/lookup', params: { number: PHONE }, headers: JSON_ACCEPT

    assert_response :success
    assert_equal true, response.parsed_body['crm']
    assert_equal({ 'id' => @sales.id, 'label' => 'Sales', 'phone' => nil }, response.parsed_body['came_in_on'])

    get '/whatsapp-chats/lookup', params: { number: '923009999999' }, headers: JSON_ACCEPT
    assert_equal({ 'crm' => false, 'came_in_on' => nil, 'lead' => nil }, response.parsed_body)
  end

  test "the lead page names the number and replies from it, for the lead's agent too" do
    sign_in @agent
    get "/whatsapp-chats/lead/#{@lead.id}", headers: JSON_ACCEPT

    assert_response :success
    body = response.parsed_body
    assert_equal @sales.id, body.dig('came_in_on', 'id')
    assert_equal @sales.id, body.dig('send', 'from', 'id'), 'a reply goes out on the chat the customer started'
    assert_equal [@primary.id, @sales.id].sort, body.dig('send', 'choices').map { |n| n['id'] }.sort,
                 'their own number, or the one the lead wrote to'
  end

  test "an agent reads and answers their lead's chat on the number it came in on" do
    sign_in @agent

    get '/whatsapp-chats/messages', params: { jid: JID, wa_number: @sales.id }, headers: JSON_ACCEPT
    assert_response :success
    assert_equal ['Is the flat available?'], response.parsed_body['messages'].map { |m| m['text'] }

    post '/whatsapp-chats/messages', params: { jid: JID, text: 'Yes, still available' }.to_json,
                                     headers: JSON_ACCEPT.merge('Content-Type' => 'application/json')
    assert_response :success
    sent = WhatsappMessage.where(company: COMPANY, from_me: true).order(:id).last
    assert_equal @primary.id, sent.whatsapp_number_id, 'without ?wa_number= it is their own number, as before'

    post "/whatsapp-chats/messages?wa_number=#{@sales.id}", params: { jid: JID, text: 'Sent from Sales' }.to_json,
                                                            headers: JSON_ACCEPT.merge('Content-Type' => 'application/json')
    assert_response :success
    sent = WhatsappMessage.where(company: COMPANY, from_me: true).order(:id).last
    assert_equal [@sales.id, 'Sent from Sales'], [sent.whatsapp_number_id, sent.body]
  end

  test 'naming another number reads nothing of it for a chat that is not their lead' do
    other = '923007777777'
    save_incoming(@sales, 'Not their lead', 1.hour.ago, phone: other)
    FakeEvolution.add_message(@sales.instance, "#{other}@s.whatsapp.net", text: 'Not their lead', at: 1.hour.ago)
    sign_in @agent

    # The agent is on the main number, so they may open any chat there -- but
    # it is read from the main number, never from Sales.
    get '/whatsapp-chats/messages', params: { jid: "#{other}@s.whatsapp.net", wa_number: @sales.id }, headers: JSON_ACCEPT
    assert_response :success
    assert_empty response.parsed_body['messages']

    get '/whatsapp-chats/lookup', params: { number: other }, headers: JSON_ACCEPT
    assert_nil response.parsed_body['came_in_on'], 'not told where a stranger wrote'
  end
end
