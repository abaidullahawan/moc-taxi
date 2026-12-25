# frozen_string_literal: true

require 'test_helper'

# "Send later" in the WhatsApp dock: WhatsappScheduling files the message,
# WhatsappScheduledMessagesJob sends it, and a reply calls it off
# (WhatsappScheduledMessage.consider). The gateway is FakeEvolution. Not
# transactional, as WhatsappTeamAndMergedTest.
class WhatsappScheduledMessagesTest < ActionDispatch::IntegrationTest
  include Devise::Test::IntegrationHelpers

  self.use_transactional_tests = false

  COMPANY = 'test'
  JSON_HEADERS = { 'Accept' => 'application/json', 'Content-Type' => 'application/json' }.freeze

  setup do
    Thread.current[:ar_connection_key] = :test
    FakeEvolution.start!
    EvolutionApi.forget_instances
    @admin = user('Sana', [:super_admin])
    @number = WhatsappNumber.for_company(COMPANY).first
    FakeEvolution.link(@number.instance, phone: '923001112222')
    @phone = "92300#{rand(1_000_000..9_999_999)}"
    @jid = "#{@phone}@s.whatsapp.net"
    sign_in @admin
  end

  teardown do
    FakeEvolution.stop!
    [WhatsappScheduledMessage, WhatsappMessage, WhatsappNumber].each { |m| m.where(company: COMPANY).delete_all }
    WhatsappScheduledMessage.delete_all
    conn = ActiveRecord::Base.connection
    written = (conn.tables - %w[schema_migrations ar_internal_metadata whatsapp_numbers]).select do |table|
      conn.select_value("SELECT 1 FROM #{conn.quote_table_name(table)} LIMIT 1")
    end
    conn.disable_referential_integrity do
      written.each { |table| conn.execute("DELETE FROM #{conn.quote_table_name(table)}") }
    end
  end

  def user(name, roles)
    User.create!(name: name, email: "wa-sch-#{SecureRandom.hex(3)}@example.com", password: 'secret-pass-1',
                 roles: roles, company_type: 'testing').tap do |u|
      UserPermission.where(user_id: u.id).update_all(can_accessed: true, is_hidden: false)
    end
  end

  def schedule(text = 'Kal milte hain 👋', at: 2.hours.from_now, **also)
    post '/whatsapp-chats/scheduled', params: { jid: @jid, text: text, send_at: at.iso8601, name: 'Bilal', **also }.to_json,
                                      headers: JSON_HEADERS
    response.parsed_body
  end

  def incoming(text, at: Time.current, jid: @jid, alt: nil)
    post '/whatsapp-events', params: {
      event: 'messages.upsert', instance: @number.instance,
      data: { 'key' => { 'id' => SecureRandom.hex(8), 'remoteJid' => jid, 'remoteJidAlt' => alt, 'fromMe' => false }.compact,
              'messageType' => 'conversation', 'message' => { 'conversation' => text }, 'messageTimestamp' => at.to_i }
    }.to_json, headers: { 'Content-Type' => 'application/json', WhatsappLive::HEADER => WhatsappLive.token(@number.instance) }
    assert_response :no_content
  end

  def run_job
    WhatsappScheduledMessagesJob.perform_now
  end

  def row
    WhatsappScheduledMessage.last
  end

  test 'waits for its time, then goes out once, under the name of whoever scheduled it' do
    body = schedule
    assert_response :success
    assert_equal ['scheduled', 'Sana', 'Bilal', @phone], body['scheduled'].values_at('status', 'by', 'name', 'phone')

    run_job
    assert_empty FakeEvolution.sent_texts

    travel_to(2.hours.from_now + 1.minute) do
      2.times { run_job }
      assert_equal [[@jid, 'Kal milte hain 👋']], FakeEvolution.sent_texts.map { |t| t.values_at('number', 'text') }
      assert_equal 'sent', row.status
      saved = WhatsappMessage.find_by(instance: @number.instance, message_id: row.message_id)
      assert_equal @admin.id, saved.sent_by_user_id

      get '/whatsapp-chats/scheduled', params: { jid: @jid }, headers: JSON_HEADERS
      assert_empty response.parsed_body['scheduled']
    end
  end

  test 'a reply calls it off, and the chat says so until dismissed' do
    schedule
    incoming('I will take it')
    assert_equal 'replied', row.status

    travel_to(3.hours.from_now) { run_job }
    assert_empty FakeEvolution.sent_texts

    get '/whatsapp-chats/scheduled', params: { jid: @jid }, headers: JSON_HEADERS
    assert_equal(['replied'], response.parsed_body['scheduled'].map { |s| s['status'] })
    delete "/whatsapp-chats/scheduled/#{row.id}", headers: JSON_HEADERS
    assert_response :success
    get '/whatsapp-chats/scheduled', params: { jid: @jid }, headers: JSON_HEADERS
    assert_empty response.parsed_body['scheduled']
  end

  test 'a reply from the private address of the same phone counts; others and old replays do not' do
    schedule
    incoming('someone else', jid: '923219999999@s.whatsapp.net')
    incoming('replayed', at: 1.hour.ago)
    assert_equal 'scheduled', row.status

    incoming('hi', jid: '277001122334455@lid', alt: @jid)
    assert_equal 'replied', row.status
  end

  test 'a reply the webhook missed still stops it, from the saved copy of the chat' do
    schedule(at: 10.minutes.from_now)
    WhatsappMessage.store(@number, [{ 'key' => { 'id' => 'late-1', 'remoteJid' => @jid, 'fromMe' => false },
                                      'messageType' => 'conversation', 'message' => { 'conversation' => 'ok' },
                                      'messageTimestamp' => 1.minute.from_now.to_i }])
    travel_to(11.minutes.from_now) { run_job }
    assert_equal 'replied', row.status
    assert_empty FakeEvolution.sent_texts
  end

  test 'sent despite a reply when that was not asked for' do
    schedule(at: 5.minutes.from_now, cancel_on_reply: false)
    incoming('ok')
    travel_to(6.minutes.from_now) { run_job }
    assert_equal 1, FakeEvolution.sent_texts.size
  end

  test 'waits for a disconnected number for an hour, then fails and says why' do
    schedule(at: 5.minutes.from_now)
    FakeEvolution.instances[@number.instance].state = 'close'
    travel_to(30.minutes.from_now) { run_job }
    assert_equal 'scheduled', row.status

    travel_to(70.minutes.from_now) { run_job }
    assert_equal 'failed', row.status
    assert_match(/not connected/, row.error)
  end

  test 'one cut off mid-send is not sent again' do
    schedule(at: 5.minutes.from_now)
    row.update_columns(status: 'sending', claimed_at: Time.current)
    travel_to(20.minutes.from_now) { run_job }
    assert_equal 'failed', row.status
    assert_empty FakeEvolution.sent_texts
  end

  test 'another environment’s companies are left alone' do
    schedule(at: 5.minutes.from_now)
    row.update_columns(company: 'production_ews')
    travel_to(6.minutes.from_now) { run_job }
    assert_equal 'scheduled', row.status
    assert_empty FakeEvolution.sent_texts
  end

  test 'can be changed and cancelled while waiting, not after' do
    schedule
    patch "/whatsapp-chats/scheduled/#{row.id}", params: { text: 'New text', send_at: 5.minutes.from_now.iso8601, cancel_on_reply: false }.to_json,
                                                 headers: JSON_HEADERS
    assert_response :success
    assert_equal ['New text', false], [row.body, row.cancel_on_reply]

    delete "/whatsapp-chats/scheduled/#{row.id}", headers: JSON_HEADERS
    assert_response :success
    assert_equal ['cancelled', @admin.id], [row.status, row.cancelled_by_id]
    travel_to(6.minutes.from_now) { run_job }
    assert_empty FakeEvolution.sent_texts

    row.update_columns(status: 'sent')
    delete "/whatsapp-chats/scheduled/#{row.id}", headers: JSON_HEADERS
    assert_response :conflict
    patch "/whatsapp-chats/scheduled/#{row.id}", params: { text: 'x', send_at: 1.hour.from_now.iso8601 }.to_json, headers: JSON_HEADERS
    assert_response :conflict
    assert_equal 'New text', row.body
  end

  test 'refuses a past or unreadable time, no text, and too many on one chat' do
    [[{ at: 1.minute.ago }, /future/], [{ at: 1.year.from_now }, /90 days/]].each do |args, message|
      schedule(**args)
      assert_response :unprocessable_entity
      assert_match message, response.parsed_body['error']
    end
    schedule('  ')
    assert_response :unprocessable_entity
    assert_match(/Type a message/, response.parsed_body['error'])
    post '/whatsapp-chats/scheduled', params: { jid: @jid, text: 'x', send_at: 'soon' }.to_json, headers: JSON_HEADERS
    assert_response :unprocessable_entity

    WhatsappScheduledMessage::MAX_PER_CHAT.times { schedule }
    assert_response :success
    schedule
    assert_response :unprocessable_entity
  end

  test 'an official number: only within 24 hours of the customer’s last message' do
    @number.update!(provider: 'cloud', phone_number_id: '1234567890', waba_id: '1234567890', access_token: 'token')
    schedule
    assert_response :unprocessable_entity
    assert_match(/template/, response.parsed_body['error'])

    WhatsappMessage.store(@number, [{ 'key' => { 'id' => 'in-1', 'remoteJid' => @jid, 'fromMe' => false },
                                      'messageType' => 'conversation', 'message' => { 'conversation' => 'price?' },
                                      'messageTimestamp' => 1.hour.ago.to_i }])
    schedule
    assert_response :success
    schedule(at: 25.hours.from_now)
    assert_response :unprocessable_entity
    assert_match(/earlier/, response.parsed_body['error'])
  end

  test 'someone without the inbox sees, makes and cancels none on a chat that is not their lead’s' do
    schedule
    id = row.id
    sign_out @admin
    sign_in user('Agent', [:staff])

    get '/whatsapp-chats/scheduled', headers: JSON_HEADERS
    assert_response :forbidden
    get '/whatsapp-chats/scheduled', params: { jid: @jid }, headers: JSON_HEADERS
    assert_response :forbidden
    schedule
    assert_response :forbidden
    delete "/whatsapp-chats/scheduled/#{id}", headers: JSON_HEADERS
    assert_response :not_found
    assert_equal 'scheduled', WhatsappScheduledMessage.find(id).status
  end

  test 'the whole inbox lists every chat’s, and the cron schedule has the job' do
    schedule
    get '/whatsapp-chats/scheduled', headers: JSON_HEADERS
    assert_equal([@jid], response.parsed_body['scheduled'].map { |s| s['jid'] })
    assert_equal 'pdf', WhatsappScheduledMessagesJob.cron_hash.dig('whatsapp_scheduled_messages', 'queue')
  end
end
