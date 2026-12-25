# frozen_string_literal: true

require 'test_helper'

# The lead page's WhatsApp history card (WhatsappChatsController#lead_history)
# and the app's saved copy behind it (WhatsappMessage): the last year with
# the lead's phone, across every company number, each outgoing message tied to
# the number and users it went out through -- or the user who sent it from the
# app. The gateway is FakeEvolution, never a real one.
#
# Not transactional, for the same reason as WhatsappNumbersTest: User and
# UserPermission open their own pools.
class WhatsappLeadHistoryTest < ActionDispatch::IntegrationTest
  include Devise::Test::IntegrationHelpers

  self.use_transactional_tests = false

  COMPANY = 'test'
  JSON_ACCEPT = { 'Accept' => 'application/json' }.freeze
  PHONE_JID = '923001234567@s.whatsapp.net'

  PHONE = '923001234567'

  setup do
    Thread.current[:ar_connection_key] = :test
    FakeEvolution.start!
    # The gateway's linked numbers are cached in SharedCache (Redis), which
    # outlives a test: another test's states leaked in.
    EvolutionApi.forget_instances
    @admin = create_user(:super_admin, 'Wa Admin')
    @agent = create_user(:salesman, 'Agent Ali')
    @other = create_user(:salesman, 'Agent Other')

    @primary = WhatsappNumber.for_company(COMPANY).first
    @sales = WhatsappNumber.create!(company: COMPANY, label: 'Sales', instance: WhatsappNumber.new_instance_name(COMPANY),
                                    user_ids: [@agent.id])
    FakeEvolution.link(@primary.instance, phone: '923001112222')
    FakeEvolution.link(@sales.instance, phone: '923003334444')
    # The default number's instance is the same in every test, and the
    # top-up's claims and marks (WhatsappHistoryJob) are in Redis: forget
    # that its history was already read, or is being read.
    forget_top_ups

    @lead = Lead.create!(name: 'Ayesha Khan', assigned_to_id: @agent.id)
    Contact.create!(contactable: @lead, mobile: '0300-1234567')
  end

  teardown do
    forget_top_ups
    FakeEvolution.stop!
    WhatsappNumber.where(company: COMPANY).delete_all
    conn = ActiveRecord::Base.connection
    written = (conn.tables - %w[schema_migrations ar_internal_metadata whatsapp_numbers]).select do |table|
      conn.select_value("SELECT 1 FROM #{conn.quote_table_name(table)} LIMIT 1")
    end
    conn.disable_referential_integrity do
      written.each { |table| conn.execute("DELETE FROM #{conn.quote_table_name(table)}") }
    end
  end

  def create_user(role, name)
    user = User.create!(name: name, email: "#{role}-#{SecureRandom.hex(3)}@example.com",
                        password: 'secret-pass-1', roles: [role], company_type: 'testing')
    UserPermission.where(user_id: user.id).update_all(can_accessed: true, is_hidden: false)
    user
  end

  # The card answers from the saved copy and queues the gateway top-up
  # (WhatsappHistoryJob); here the job runs inside the request, before the
  # copy is read, as if the card had polled until it was done.
  def history
    perform_enqueued_jobs(only: WhatsappHistoryJob) do
      get "/whatsapp-chats/lead/#{@lead.id}", headers: JSON_ACCEPT
    end
    assert_response :success
    response.parsed_body
  end

  # The gateway's numbers changed state mid-test: the next request reads them again.
  def close_every_number
    FakeEvolution.instances.each_value { |i| i.state = 'close' }
    EvolutionApi.forget_instances
  end

  test 'a year across every linked number, oldest first, each tied to who sent it' do
    FakeEvolution.add_message(@primary.instance, PHONE_JID, text: 'Too old', at: 13.months.ago, push_name: 'Ayesha K')
    FakeEvolution.add_message(@primary.instance, PHONE_JID, text: 'Is the plot available?', at: 10.days.ago, push_name: 'Ayesha K')
    FakeEvolution.add_message(@sales.instance, PHONE_JID, text: 'Yes, 5 marla left', at: 9.days.ago, from_me: true)
    sign_in @admin

    body = history

    assert_equal 'open', body['state']
    assert_equal ['Is the plot available?', 'Yes, 5 marla left'], body['messages'].map { |m| m['text'] }
    assert_equal [@primary.id, @sales.id], body['messages'].map { |m| m['number_id'] }
    assert_equal [false, true], body['messages'].map { |m| m['from_me'] }

    assert_equal 'Ayesha K', body.dig('contact', 'whatsapp_name')
    assert_equal ['923001234567'], body.dig('contact', 'phones')
    assert_equal 'Agent Ali', body.dig('contact', 'assigned_to')

    sales = body['numbers'].find { |n| n['id'] == @sales.id }
    assert_equal ['Agent Ali'], sales['users']
    assert_equal 1, sales['count']

    # Saved, the 4-month-old one included only if fetched; never twice.
    history
    assert_equal 2, WhatsappMessage.where(company: COMPANY, phone: '923001234567').where(sent_at: 1.year.ago..).count
  end

  test 'saved history stays when the gateway loses it or the number is unlinked' do
    FakeEvolution.add_message(@sales.instance, PHONE_JID, text: 'Site visit on Friday?', at: 3.days.ago, push_name: 'Ayesha K')
    sign_in @admin
    history

    FakeEvolution.messages.clear
    close_every_number
    body = history

    assert_equal 'open', body['state']
    assert_equal ['Site visit on Friday?'], body['messages'].map { |m| m['text'] }
    assert_equal 'Ayesha K', body.dig('contact', 'whatsapp_name')
  end

  test 'the webhook saves new messages and moves their ticks forward only' do
    post '/whatsapp-events', params: {
      event: 'send.message', instance: @sales.instance,
      data: { key: { id: 'WEBHOOK1', remoteJid: PHONE_JID, fromMe: true },
              message: { conversation: 'Price list attached' }, messageTimestamp: 1.hour.ago.to_i, status: 'SERVER_ACK' }
    }.to_json, headers: { 'Content-Type' => 'application/json', WhatsappLive::HEADER => WhatsappLive.token(@sales.instance) }
    assert_response :no_content

    row = WhatsappMessage.find_by!(instance: @sales.instance, message_id: 'WEBHOOK1')
    assert_equal ['923001234567', COMPANY, 'sent', @sales.id], [row.phone, row.company, row.status, row.whatsapp_number_id]

    tick = lambda do |status|
      post '/whatsapp-events', params: { event: 'messages.update', instance: @sales.instance,
                                         data: { keyId: 'WEBHOOK1', remoteJid: PHONE_JID, status: status } }.to_json,
                               headers: { 'Content-Type' => 'application/json', WhatsappLive::HEADER => WhatsappLive.token(@sales.instance) }
    end
    tick.call('READ')
    tick.call('DELIVERY_ACK')
    assert_equal 'read', row.reload.status
  end

  test 'a message sent from the dock is saved with the user who sent it' do
    sign_in @admin
    post '/whatsapp-chats/messages', params: { jid: PHONE_JID, text: 'Hello from the office' },
                                     headers: { 'Accept' => 'application/json' }
    assert_response :success

    body = history
    sent = body['messages'].find { |m| m['text'] == 'Hello from the office' }
    assert sent, 'the sent message is not in the history'
    assert_equal 'Wa Admin', sent['sent_by']
    assert_equal @primary.id, sent['number_id']
  end

  test 'pages back until the window is covered' do
    stub_page_size(2) do
      5.times { |i| FakeEvolution.add_message(@primary.instance, PHONE_JID, text: "m#{i}", at: (20 - i).days.ago) }
      sign_in @admin

      assert_equal %w[m0 m1 m2 m3 m4], history['messages'].map { |m| m['text'] }
    end
  end

  test 'the assigned agent sees their lead; another agent gets nothing' do
    FakeEvolution.add_message(@sales.instance, PHONE_JID, text: 'Hello', at: 1.day.ago, from_me: true)

    sign_in @agent
    assert_equal ['Hello'], history['messages'].map { |m| m['text'] }
    sign_out @agent

    sign_in @other
    get "/whatsapp-chats/lead/#{@lead.id}", headers: JSON_ACCEPT
    assert_response :not_found
  end

  test 'a lead with no phone, and a company with nothing linked, say so' do
    @lead.contact.update!(mobile: '')
    sign_in @admin
    assert_equal 'no_phone', history['state']

    @lead.contact.update!(mobile: '03001234567')
    close_every_number
    assert_equal 'close', history['state']
  end

  test 'the card says where a message would go from: own number, or any for the whole inbox' do
    sign_in @agent
    send = history['send']
    assert_equal @sales.id, send.dig('from', 'id')
    assert_equal [@sales.id], send['choices'].map { |n| n['id'] }
    assert_equal ['923001234567'], send['to']
    sign_out @agent

    sign_in @admin
    send = history['send']
    assert_equal @primary.id, send.dig('from', 'id')
    assert_equal [@primary.id, @sales.id].sort, send['choices'].map { |n| n['id'] }.sort
  end

  test 'an agent whose own number is not linked is told so, not given another' do
    FakeEvolution.instances[@sales.instance].state = 'close'
    sign_in @agent

    send = history['send']
    assert_nil send['from']
    assert_match(/“Sales” is not linked/, send['reason'])
  end

  test 'an agent messages their lead from the card: sent from their own number, saved with their name' do
    sign_in @agent
    # wa_number names the default number; an agent cannot choose, so it is ignored.
    post "/whatsapp-chats/messages?wa_number=#{@primary.id}", params: { number: '923001234567', text: 'Following up on the plot' },
                                                              headers: JSON_ACCEPT
    assert_response :success

    sent = history['messages'].find { |m| m['text'] == 'Following up on the plot' }
    assert sent, 'the sent message is not in the history'
    assert_equal ['Agent Ali', @sales.id], [sent['sent_by'], sent['number_id']]

    sign_out @agent
    sign_in @other
    post '/whatsapp-chats/messages', params: { number: '923001234567', text: 'Not my lead' }, headers: JSON_ACCEPT
    assert_response :forbidden
  end

  test 'a number not on WhatsApp is refused with a message, not an error page' do
    FakeEvolution.off_whatsapp << '924235761234'
    @lead.contact.update!(mobile: '0300-1234567, 042-35761234')
    sign_in @agent

    post '/whatsapp-chats/messages', params: { number: '924235761234', text: 'Hello' }, headers: JSON_ACCEPT

    assert_response :unprocessable_entity
    assert_equal '+924235761234 is not on WhatsApp.', response.parsed_body['error']
  end

  test 'a PDF sent on WhatsApp is saved with the user who sent it' do
    answer = { 'key' => { 'id' => 'PDF1', 'remoteJid' => PHONE_JID, 'fromMe' => true },
               'message' => { 'documentMessage' => { 'fileName' => 'Invoice-12.pdf' } },
               'messageTimestamp' => Time.current.to_i, 'status' => 'PENDING' }
    WhatsappDocumentJob.new.send(:keep, { 'instance' => @sales.instance, 'phone' => '0300 1234567', 'user_id' => @agent.id }, answer)

    row = WhatsappMessage.find_by!(message_id: 'PDF1')
    assert_equal [@agent.id, '923001234567', 'Invoice-12.pdf', true], [row.sent_by_user_id, row.phone, row.file_name, row.media]
  end

  test 'the lead page carries the card' do
    sign_in @admin

    get "/leads/#{@lead.id}", headers: { 'Accept' => 'text/html' }

    assert_response :success
    assert_select "#lead-whatsapp[data-lead-wa-url=?]", "/whatsapp-chats/lead/#{@lead.id}"
    assert_select '#lead-whatsapp[data-lead-wa-send-url="/whatsapp-chats/messages"][data-lead-wa-media-url="/whatsapp-chats/media"]'
    assert_select '#lead-whatsapp [data-lead-wa-form] textarea[data-lead-wa-input]'
  end

  private

  # The top-up's page size (WhatsappHistoryJob::PER_PAGE), the card's own
  # reads having moved there.
  def stub_page_size(value)
    old = WhatsappHistoryJob::PER_PAGE
    WhatsappHistoryJob.send(:remove_const, :PER_PAGE)
    WhatsappHistoryJob.const_set(:PER_PAGE, value)
    yield
  ensure
    WhatsappHistoryJob.send(:remove_const, :PER_PAGE)
    WhatsappHistoryJob.const_set(:PER_PAGE, old)
  end

  def forget_top_ups
    [@primary, @sales].compact.each do |number|
      %i[claimed running synced error].each { |kind| SharedCache.delete(WhatsappHistoryJob.key(kind, number, PHONE)) }
    end
  end
end
