# frozen_string_literal: true

require 'test_helper'
require 'minitest/mock'

# A number that shows Linked but has stopped receiving (WhatsappHealth,
# 2026-12-12): Settings → WhatsApp warns and offers "Restart connection",
# WhatsappHealthJob restarts it on its own (once per RESTART_EVERY), and the
# Inbox list says so. The gateway is FakeEvolution.
class WhatsappHealthTest < ActionDispatch::IntegrationTest
  include Devise::Test::IntegrationHelpers

  self.use_transactional_tests = false

  COMPANY = 'test'
  HTML = { 'Accept' => 'text/html' }.freeze
  JSON_ACCEPT = { 'Accept' => 'application/json' }.freeze

  setup do
    Thread.current[:ar_connection_key] = :test
    FakeEvolution.start!
    EvolutionApi.forget_instances
    @admin = User.create!(name: 'Wa Health', email: "wa-health-#{SecureRandom.hex(3)}@example.com",
                          password: 'secret-pass-1', roles: [:super_admin], company_type: 'testing')
    UserPermission.where(user_id: @admin.id).update_all(can_accessed: true, is_hidden: false)
    @primary = WhatsappNumber.for_company(COMPANY).first
    @sales = WhatsappNumber.create!(company: COMPANY, label: 'Sales', instance: WhatsappNumber.new_instance_name(COMPANY))
    FakeEvolution.link(@primary.instance, phone: '923001112222')
    FakeEvolution.link(@sales.instance, phone: '923003334444')
    [@primary, @sales].each do |n|
      FileUtils.rm_f(WhatsappHealth.state_path(n.instance))
      WhatsappCache.store.delete("whatsapp-health/quiet/#{n.id}")
    end
  end

  teardown do
    FakeEvolution.stop!
    [@primary, @sales].compact.each { |n| FileUtils.rm_f(WhatsappHealth.state_path(n.instance)) }
    WhatsappMessage.where(company: COMPANY).delete_all
    WhatsappNumber.where(company: COMPANY).where.not(id: @primary.id).delete_all
    conn = ActiveRecord::Base.connection
    written = (conn.tables - %w[schema_migrations ar_internal_metadata whatsapp_numbers]).select do |table|
      conn.select_value("SELECT 1 FROM #{conn.quote_table_name(table)} LIMIT 1")
    end
    conn.disable_referential_integrity do
      written.each { |table| conn.execute("DELETE FROM #{conn.quote_table_name(table)}") }
    end
  end

  def received(number, at, from_me: false)
    WhatsappMessage.create!(company: COMPANY, whatsapp_number_id: number.id, instance: number.instance,
                            message_id: SecureRandom.hex(8), remote_jid: '923219998877@s.whatsapp.net',
                            phone: '923219998877', from_me: from_me, body: 'hi', sent_at: at)
  end

  def states
    EvolutionApi.instances
  end

  test 'quiet means linked, received before, and nothing for a day' do
    received(@primary, 2.days.ago)
    received(@sales, 1.hour.ago)
    third = WhatsappNumber.create!(company: COMPANY, label: 'New', instance: WhatsappNumber.new_instance_name(COMPANY))
    FakeEvolution.link(third.instance, phone: '923005556666')

    health = WhatsappHealth.for([@primary, @sales, third], states)

    assert health[@primary.id].quiet?
    assert_in_delta 2.days.ago.to_i, health[@primary.id].last_in.to_i, 5
    assert_not health[@sales.id].quiet?
    # Never received anything: new, not broken.
    assert_not health[third.id].quiet?
    assert_nil health[third.id].last_in
  end

  test 'own replies do not count as receiving, and an unlinked number is not quiet' do
    received(@primary, 3.days.ago)
    received(@primary, 1.hour.ago, from_me: true)
    FakeEvolution.instances[@sales.instance].state = 'close'
    received(@sales, 3.days.ago)

    health = WhatsappHealth.for([@primary, @sales], states)

    assert health[@primary.id].quiet?
    assert_not health[@sales.id].quiet?
  end

  test 'the job restarts a quiet number once, and not again within RESTART_EVERY' do
    received(@primary, 2.days.ago)
    received(@sales, 10.minutes.ago)

    assert_equal ['Main number'], WhatsappHealthJob.new.perform
    assert FakeEvolution.called?(:post, "/instance/restart/#{@primary.instance}")
    assert_not FakeEvolution.called?(:post, "/instance/restart/#{@sales.instance}")

    FakeEvolution.calls.clear
    assert_equal [], WhatsappHealthJob.new.perform(1.hour.from_now)
    assert_not FakeEvolution.called?(:post, "/instance/restart/#{@primary.instance}")

    assert_equal ['Main number'], WhatsappHealthJob.new.perform((WhatsappHealth::RESTART_EVERY + 1.minute).from_now)
  end

  # ── lagging: receiving only held-back messages, hours late ─────────────
  # A messages.upsert webhook for number, of messages sent at each of times.
  def arrive(number, *times, from_me: false, jid: '923219998877@s.whatsapp.net')
    data = times.map do |t|
      { 'key' => { 'id' => SecureRandom.hex(8).upcase, 'remoteJid' => jid, 'fromMe' => from_me },
        'message' => { 'conversation' => 'hello' }, 'messageType' => 'conversation', 'messageTimestamp' => t.to_i }
    end
    WhatsappEventsEndpoint.process(number.instance, { 'event' => 'messages.upsert', 'instance' => number.instance,
                                                      'data' => data.one? ? data.first : { 'messages' => data } })
  end

  test 'messages arriving hours late, none on time, is lagging, not quiet' do
    received(@primary, 3.days.ago)
    arrive(@primary, 26.hours.ago, 25.hours.ago, 20.hours.ago) # a held-back batch
    arrive(@sales, 1.minute.ago)

    health = WhatsappHealth.for([@primary, @sales], states)

    assert health[@primary.id].lagging?
    assert_not health[@primary.id].quiet?, 'it is receiving, only late'
    assert_equal 3, health[@primary.id].late_count
    assert_not health[@sales.id].lagging?
    assert_in_delta Time.current.to_i, health[@sales.id].on_time_at.to_i, 5
  end

  test 'one message on time ends lagging, and our own, status and undated ones do not count' do
    arrive(@primary, 5.hours.ago, 4.hours.ago, from_me: true)
    arrive(@primary, 5.hours.ago, jid: 'status@broadcast')
    arrive(@primary, Time.zone.at(0), Time.zone.at(0), Time.zone.at(0)) # some held-back ones say 1970
    arrive(@primary, 30.days.ago, 30.days.ago, 30.days.ago) # old history, not lag
    assert_not WhatsappHealth.for([@primary], states)[@primary.id].lagging?

    arrive(@primary, 5.hours.ago, 4.hours.ago, 3.hours.ago)
    assert WhatsappHealth.for([@primary], states)[@primary.id].lagging?

    arrive(@primary, 1.minute.ago)
    assert_not WhatsappHealth.for([@primary], states)[@primary.id].lagging?
  end

  test 'the job restarts the one lagging number furthest behind, each run until it is on time' do
    arrive(@primary, 5.hours.ago, 4.hours.ago, 3.hours.ago)
    arrive(@sales, 5.hours.ago, 4.hours.ago, 3.hours.ago, 2.hours.ago)

    assert_equal ['Sales'], WhatsappHealthJob.new.perform
    assert_not FakeEvolution.called?(:post, "/instance/restart/#{@primary.instance}"), 'one batch at a time'

    FakeEvolution.calls.clear
    travel 30.minutes do
      # No new late ones within the hour for Sales? Its batch still counts.
      assert_includes WhatsappHealthJob.new.perform, 'Sales'
      arrive(@sales, 10.seconds.ago)
      assert_equal ['Main number'], WhatsappHealthJob.new.perform
    end
  end

  test 'Settings and the Inbox say a lagging number is receiving late' do
    arrive(@primary, 5.hours.ago, 4.hours.ago, 3.hours.ago)
    sign_in @admin

    get '/settings/whatsapp', headers: HTML
    assert_select "#wa-number-#{@primary.id} [data-wa-lagging]", /arriving hours late/
    assert_select "#wa-number-#{@primary.id} [data-wa-quiet]", 0

    get '/whatsapp-chats', headers: JSON_ACCEPT, params: { wa_number: @primary.id }
    quiet = JSON.parse(response.body)['quiet']
    assert_equal ['Main number', true], [quiet['label'], quiet['late']]
  end

  test 'the job is in the cron schedule every save writes' do
    loaded = nil
    Sidekiq::Cron::Job.stub(:load_from_hash!, ->(hash) { loaded = hash }) { EmailSchedule.apply! }

    assert_includes loaded.keys, WhatsappHealthJob::CRON_NAME
    assert_match %r{\A\*/30 }, loaded[WhatsappHealthJob::CRON_NAME]['cron']
  end

  test 'Settings → WhatsApp warns about a quiet number and offers a restart' do
    received(@primary, 2.days.ago)
    received(@sales, 1.hour.ago)
    sign_in @admin

    get '/settings/whatsapp', headers: HTML

    assert_response :success
    assert_select "#wa-number-#{@primary.id} [data-wa-quiet]", /No messages received since/
    assert_select "#wa-number-#{@primary.id} [data-wa-quiet] form[action='/settings/whatsapp/numbers/#{@primary.id}/restart']"
    assert_select "#wa-number-#{@sales.id} [data-wa-quiet]", 0
    assert_select "#wa-number-#{@sales.id} [data-wa-last-in]", /Last message received about 1 hour ago/
  end

  test 'after a restart that changed nothing, the warning says the phone has to re-link' do
    received(@primary, 2.days.ago)
    WhatsappHealth.restart!(@primary, now: 1.hour.ago)
    sign_in @admin

    get '/settings/whatsapp', headers: HTML

    assert_select "#wa-number-#{@primary.id} [data-wa-quiet]", /was reconnected at .* still nothing came in/m
  end

  test 'Restart connection restarts that number only' do
    sign_in @admin

    post "/settings/whatsapp/numbers/#{@sales.id}/restart"

    assert_redirected_to "/settings/whatsapp#wa-number-#{@sales.id}"
    assert_match(/was reconnected/, flash[:notice])
    assert FakeEvolution.called?(:post, "/instance/restart/#{@sales.instance}")
    assert_not FakeEvolution.called?(:post, "/instance/restart/#{@primary.instance}")
    assert WhatsappHealth.restarted_at(@sales)
  end

  test 'the Inbox list carries the quiet notice for its number' do
    received(@primary, 2.days.ago)
    sign_in @admin

    get '/whatsapp-chats', headers: JSON_ACCEPT, params: { wa_number: @primary.id }

    assert_response :success
    body = JSON.parse(response.body)
    assert_equal 'Main number', body.dig('quiet', 'label')
    assert body.dig('quiet', 'since').present?

    received(@sales, 1.hour.ago)
    get '/whatsapp-chats', headers: JSON_ACCEPT, params: { wa_number: @sales.id }
    assert_nil JSON.parse(response.body)['quiet']
  end
end
