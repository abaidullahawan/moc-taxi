# frozen_string_literal: true

require 'test_helper'

# The WhatsApp welcome message: Settings → WhatsApp saves it
# (WhatsappSetting), the webhook spots a chat's first message
# (WhatsappWelcome) and WhatsappWelcomeJob replies from the same number. The
# gateway is FakeEvolution, never a real one.
#
# Not transactional, for the same reason as WhatsappNumbersTest: User and
# UserPermission open their own pools.
class WhatsappWelcomeTest < ActionDispatch::IntegrationTest
  include Devise::Test::IntegrationHelpers

  self.use_transactional_tests = false

  COMPANY = 'test'
  WELCOME = 'Assalam o Alaikum! Thanks for contacting us, we will reply shortly.'

  setup do
    Thread.current[:ar_connection_key] = :test
    FakeEvolution.start!
    @number = WhatsappNumber.for_company(COMPANY).first
    FakeEvolution.link(@number.instance, phone: '923001112222')
    @setting = WhatsappSetting.for(COMPANY)
    @setting.update!(welcome_enabled: true, welcome_message: WELCOME)
    # A fresh customer each test: the claim lives in the (shared) Redis.
    @phone = "92300#{rand(1_000_000..9_999_999)}"
    @jid = "#{@phone}@s.whatsapp.net"
  end

  teardown do
    FakeEvolution.stop!
    Sidekiq.redis { |r| r.del("moc:whatsapp:welcome:#{@number.instance}:#{@jid}") }
    WhatsappMessage.where(company: COMPANY).delete_all
    WhatsappSetting.where(company: COMPANY).delete_all
    WhatsappNumber.where(company: COMPANY).delete_all
    conn = ActiveRecord::Base.connection
    written = (conn.tables - %w[schema_migrations ar_internal_metadata whatsapp_numbers]).select do |table|
      conn.select_value("SELECT 1 FROM #{conn.quote_table_name(table)} LIMIT 1")
    end
    conn.disable_referential_integrity do
      written.each { |table| conn.execute("DELETE FROM #{conn.quote_table_name(table)}") }
    end
  end

  # One incoming message, as Evolution's webhook posts it.
  def incoming(text, at: Time.current, id: SecureRandom.hex(8), jid: @jid)
    post '/whatsapp-events', params: {
      event: 'messages.upsert', instance: @number.instance,
      data: { 'key' => { 'id' => id, 'remoteJid' => jid, 'fromMe' => false }, 'pushName' => 'Bilal',
              'messageType' => 'conversation', 'message' => { 'conversation' => text }, 'messageTimestamp' => at.to_i }
    }.to_json, headers: { 'Content-Type' => 'application/json', WhatsappLive::HEADER => WhatsappLive.token(@number.instance) }
    assert_response :no_content
  end

  def sent_texts
    FakeEvolution.messages[[@number.instance, @jid]].select { |m| m['key']['fromMe'] }.map { |m| m.dig('message', 'conversation') }
  end

  test 'a first message is welcomed once, from the number it was sent to, and the welcome is saved' do
    incoming('Hi, is the 5 marla plot available?')

    assert_enqueued_jobs 1, only: WhatsappWelcomeJob
    perform_enqueued_jobs(only: WhatsappWelcomeJob)

    assert_equal [WELCOME], sent_texts
    saved = WhatsappMessage.find_by(instance: @number.instance, remote_jid: @jid, from_me: true)
    assert_equal WELCOME, saved&.body
  end

  test 'several messages in a row get one welcome' do
    incoming('Hi')
    incoming('Price?')
    incoming('Is it available?')

    assert_enqueued_jobs 1, only: WhatsappWelcomeJob
    perform_enqueued_jobs(only: WhatsappWelcomeJob)
    assert_equal [WELCOME], sent_texts
  end

  test 'a chat with earlier messages in the app is not welcomed' do
    WhatsappMessage.store(@number, [{ 'key' => { 'id' => 'old-1', 'remoteJid' => @jid, 'fromMe' => false },
                                      'messageType' => 'conversation', 'message' => { 'conversation' => 'Last month' },
                                      'messageTimestamp' => 20.days.ago.to_i }])

    incoming('Hello again')

    assert_no_enqueued_jobs only: WhatsappWelcomeJob
  end

  test 'someone the company messaged first is not welcomed when they reply' do
    WhatsappMessage.store(@number, [{ 'key' => { 'id' => 'pdf-1', 'remoteJid' => @jid, 'fromMe' => true },
                                      'messageType' => 'conversation', 'message' => { 'conversation' => 'Your invoice' },
                                      'messageTimestamp' => 1.minute.ago.to_i }])

    incoming('Thanks, received')

    assert_no_enqueued_jobs only: WhatsappWelcomeJob
  end

  test 'history only the gateway has stops the welcome in the job' do
    FakeEvolution.add_message(@number.instance, @jid, text: 'From before the app kept a copy', at: 1.year.ago)

    incoming('Hi')
    perform_enqueued_jobs(only: WhatsappWelcomeJob)

    assert_empty sent_texts
  end

  test 'nothing is sent when the welcome is off, or for an old replayed message' do
    @setting.update!(welcome_enabled: false)
    incoming('Hi')
    assert_no_enqueued_jobs only: WhatsappWelcomeJob

    @setting.update!(welcome_enabled: true)
    incoming('Replayed after a reconnect', at: 2.hours.ago)
    assert_no_enqueued_jobs only: WhatsappWelcomeJob
  end

  test 'turned off between the message and the job: nothing is sent' do
    incoming('Hi')
    @setting.update!(welcome_enabled: false)
    perform_enqueued_jobs(only: WhatsappWelcomeJob)

    assert_empty sent_texts
  end

  test 'settings: the welcome card saves its own fields and leaves the lead settings alone' do
    @setting.update!(lead_mode: 'auto', welcome_enabled: false, welcome_message: nil)
    admin = User.create!(name: 'Wa Admin', email: "wa-admin-#{SecureRandom.hex(3)}@example.com",
                         password: 'secret-pass-1', roles: [:super_admin], company_type: 'testing')
    UserPermission.where(user_id: admin.id).update_all(can_accessed: true, is_hidden: false)
    sign_in admin

    get '/settings/whatsapp', headers: { 'Accept' => 'text/html' }
    assert_response :success
    assert_select '#wa-welcome textarea[name="whatsapp_setting[welcome_message]"]'

    patch '/settings/whatsapp', params: { whatsapp_setting: { welcome_enabled: '1', welcome_message: '' } }
    assert_redirected_to '/settings/whatsapp#wa-welcome'
    refute WhatsappSetting.for(COMPANY).welcome_enabled?, 'turning it on with no text is refused'

    patch '/settings/whatsapp', params: { whatsapp_setting: { welcome_enabled: '1', welcome_message: "  #{WELCOME}\n" } }
    setting = WhatsappSetting.for(COMPANY)
    assert setting.welcome?
    assert_equal WELCOME, setting.welcome_message
    assert_equal 'auto', setting.lead_mode

    patch '/settings/whatsapp', params: { whatsapp_setting: { lead_mode: 'manual', lead_source_id: '' } }
    setting.reload
    assert_equal 'manual', setting.lead_mode
    assert setting.welcome?, 'the lead form leaves the welcome alone'
  end
end
