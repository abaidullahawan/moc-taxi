# frozen_string_literal: true

require 'test_helper'

# WhatsappChatList: Evolution's findChats kept until the number has news.
class WhatsappChatListTest < ActiveSupport::TestCase
  INSTANCE = 'mocpos-chat-list-test'
  CUSTOMER = '923001230001@s.whatsapp.net'

  setup do
    FakeEvolution.start!
    FakeEvolution.link(INSTANCE, phone: '923001112222')
    FakeEvolution.chats[INSTANCE] << CUSTOMER
    @saved_webhook = ENV['EVOLUTION_WEBHOOK_URL']
    ENV['EVOLUTION_WEBHOOK_URL'] = 'https://crm.example.test/whatsapp-events'
    forget
    @gateway = EvolutionApi.new(INSTANCE)
  end

  teardown do
    forget
    @saved_webhook ? ENV['EVOLUTION_WEBHOOK_URL'] = @saved_webhook : ENV.delete('EVOLUTION_WEBHOOK_URL')
    FakeEvolution.stop!
  end

  test 'the list is asked of Evolution once, then kept' do
    assert_equal [CUSTOMER], WhatsappChatList.fetch(@gateway).map { |c| c['remoteJid'] }
    assert_equal [CUSTOMER], WhatsappChatList.fetch(@gateway).map { |c| c['remoteJid'] }
    assert_equal 1, find_chats_calls
  end

  test 'a message in or out makes the next load ask again; a tick does not' do
    WhatsappChatList.fetch(@gateway)
    WhatsappChatList.changed(INSTANCE, { 'event' => 'messages.update' })
    WhatsappChatList.fetch(@gateway)
    assert_equal 1, find_chats_calls

    %w[messages.upsert send.message connection.update].each_with_index do |event, i|
      sleep 0.01 # news after the kept list's stamp
      WhatsappChatList.changed(INSTANCE, { 'event' => event })
      WhatsappChatList.fetch(@gateway)
      assert_equal i + 2, find_chats_calls, event
    end
  end

  test 'news while findChats runs is newer than the list it returns' do
    news = nil
    gateway = @gateway
    gateway.define_singleton_method(:chats) do |**|
      result = super()
      news = Time.now.to_f + 1 # a message lands mid-fetch
      WhatsappCache.store.write(WhatsappChatList.news_key(instance), news)
      result
    end
    WhatsappChatList.fetch(gateway)
    WhatsappChatList.fetch(gateway)
    assert_equal 2, find_chats_calls
  end

  test 'the webhook endpoint reports news for its instance' do
    WhatsappChatList.fetch(@gateway)
    sleep 0.01
    WhatsappEventsEndpoint.process(INSTANCE, { 'event' => 'messages.upsert', 'instance' => INSTANCE, 'data' => {} })
    WhatsappChatList.fetch(@gateway)
    assert_equal 2, find_chats_calls
  end

  test 'a dock that has heard nothing for a while gets a list at most a minute old' do
    WhatsappChatList.page(@gateway, 1)
    WhatsappChatList.page(@gateway, 1, max_age: WhatsappChatList::CHECK_AGE)
    assert_equal 1, find_chats_calls

    travel 2.minutes do
      WhatsappChatList.page(@gateway, 1)
      assert_equal 1, find_chats_calls, 'other loads trust the webhook'
      WhatsappChatList.page(@gateway, 1, max_age: WhatsappChatList::CHECK_AGE)
      assert_equal 2, find_chats_calls
    end
  end

  test 'for the search an old copy of every chat is answered with at once, latest chats added, and renewed behind' do
    WhatsappChatList.every(@gateway)
    late = '923001230002@s.whatsapp.net'
    FakeEvolution.chats[INSTANCE] << late
    travel 30.minutes do
      WhatsappChatList.fetch(@gateway)
      calls = find_chats_calls
      assert_enqueued_jobs 1, only: WhatsappChatListJob do
        2.times { assert_equal [CUSTOMER, late], WhatsappChatList.every(@gateway, wait: false).pluck('remoteJid').sort }
      end
      assert_equal calls, find_chats_calls
      WhatsappChatListJob.perform_now(INSTANCE)
      assert_equal calls + 1, find_chats_calls
    end
    travel 5.hours do
      calls = find_chats_calls
      WhatsappChatList.every(@gateway, wait: false)
      assert_equal calls + 1, find_chats_calls, 'too old to answer with'
    end
  end

  # ── glance: the dock's list, never waited for ─────────────────────────────

  test 'a dock asking on its own is shown the kept list, read again behind it once for all of them' do
    WhatsappChatList.glance(@gateway)
    late = '923001230002@s.whatsapp.net'
    FakeEvolution.chats[INSTANCE] << late
    travel 2.minutes do
      assert_enqueued_jobs 1, only: WhatsappLatestChatsJob do
        5.times do
          list = WhatsappChatList.glance(@gateway, check: true)
          assert_equal [[CUSTOMER], nil], [jids(list), list[:wanted]]
        end
      end
      assert_equal 1, find_chats_calls, 'no request waited for findChats'

      WhatsappLatestChatsJob.perform_now(INSTANCE)
      assert_equal 2, find_chats_calls
      assert_no_enqueued_jobs(only: WhatsappLatestChatsJob) do
        assert_equal [CUSTOMER, late], jids(WhatsappChatList.glance(@gateway, check: true))
      end
    end
  end

  test 'news does not make a check read a list under a minute old again; opening the dock does' do
    WhatsappChatList.glance(@gateway)
    sleep 0.01
    WhatsappChatList.changed(INSTANCE, { 'event' => 'messages.upsert' })
    assert_no_enqueued_jobs(only: WhatsappLatestChatsJob) { WhatsappChatList.glance(@gateway, check: true) }

    list = nil
    assert_enqueued_with(job: WhatsappLatestChatsJob, args: [INSTANCE], queue: 'whatsapp') { list = WhatsappChatList.glance(@gateway) }
    assert_operator list[:wanted], :>, list[:at]
    assert_equal 1, find_chats_calls
  end

  test 'the docks are told when the list is in, with a time that satisfies the one that asked' do
    WhatsappChatList.glance(@gateway)
    sleep 0.01
    WhatsappChatList.changed(INSTANCE, { 'event' => 'messages.upsert' })
    wanted = WhatsappChatList.glance(@gateway)[:wanted]
    told = announced { WhatsappLatestChatsJob.perform_now(INSTANCE) }
    assert_equal [[INSTANCE, 'list']], told.map { |instance, event| [instance, event[:type]] }
    assert_operator told.first.last[:at], :>=, wanted
  end

  test 'a dock that asks while a reading runs gets another after it' do
    WhatsappChatList.glance(@gateway)
    sleep 0.01
    WhatsappChatList.changed(INSTANCE, { 'event' => 'messages.upsert' })
    WhatsappChatList.glance(@gateway)
    original = EvolutionApi.instance_method(:chats)
    test = self
    gateway = EvolutionApi.new(INSTANCE)
    gateway.define_singleton_method(:chats) do |**options|
      WhatsappChatList.glance(test.instance_variable_get(:@gateway))
      original.bind_call(self, **options)
    end
    assert_enqueued_jobs(1, only: WhatsappLatestChatsJob) { WhatsappChatList.read_behind(gateway) }
    assert_no_enqueued_jobs(only: WhatsappLatestChatsJob) { WhatsappChatList.read_behind(@gateway) }
  end

  test 'nothing kept, or only an hour-old list: the gateway is asked at once' do
    assert_no_enqueued_jobs(only: WhatsappLatestChatsJob) do
      assert_equal [CUSTOMER], jids(WhatsappChatList.glance(@gateway, check: true))
      travel(61.minutes) { WhatsappChatList.glance(@gateway, check: true) }
    end
    assert_equal 2, find_chats_calls
  end

  test 'a reading Sidekiq never got to is done by one request, and only one' do
    WhatsappChatList.glance(@gateway)
    travel(2.minutes) { WhatsappChatList.glance(@gateway, check: true) } # queued, never run
    travel 5.minutes do
      3.times { assert_nil WhatsappChatList.glance(@gateway, check: true)[:wanted] }
      assert_equal 2, find_chats_calls
    end
  end

  test 'a reading the gateway fails leaves the kept list, and the next check asks again' do
    WhatsappChatList.glance(@gateway)
    travel 2.minutes do
      WhatsappChatList.glance(@gateway, check: true)
      failing = EvolutionApi.new(INSTANCE)
      failing.define_singleton_method(:chats) { |**| raise EvolutionApi::Error, 'timed out' }
      assert_raises(EvolutionApi::Error) { WhatsappChatList.read_behind(failing) }
      assert_enqueued_jobs(1, only: WhatsappLatestChatsJob) do
        assert_equal [CUSTOMER], jids(WhatsappChatList.glance(@gateway, check: true))
      end
    end
  end

  test 'without the webhook nothing would say the list moved: never kept' do
    ENV.delete('EVOLUTION_WEBHOOK_URL')
    2.times { WhatsappChatList.fetch(@gateway) }
    assert_equal 2, find_chats_calls
  end

  private

  def find_chats_calls
    FakeEvolution.calls.count { |verb, path| verb == :post && path == "/chat/findChats/#{INSTANCE}" }
  end

  def jids(list)
    list[:chats].pluck('remoteJid')
  end

  # [[instance, event], …] sent to the docks during the block.
  def announced
    told = []
    original = WhatsappLive.method(:announce)
    WhatsappLive.define_singleton_method(:announce) { |instance, event| told << [instance, event] }
    yield
    told
  ensure
    WhatsappLive.define_singleton_method(:announce, original)
  end

  # The test cache is the shared tmp/cache: only this test's keys go.
  def forget
    WhatsappCache.store.delete(WhatsappChatList.key(INSTANCE))
    WhatsappCache.store.delete(WhatsappChatList.news_key(INSTANCE))
    WhatsappCache.store.delete(WhatsappChatList.asked_key(INSTANCE))
  end
end
