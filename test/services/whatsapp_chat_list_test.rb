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

  test 'without the webhook nothing would say the list moved: never kept' do
    ENV.delete('EVOLUTION_WEBHOOK_URL')
    2.times { WhatsappChatList.fetch(@gateway) }
    assert_equal 2, find_chats_calls
  end

  private

  def find_chats_calls
    FakeEvolution.calls.count { |verb, path| verb == :post && path == "/chat/findChats/#{INSTANCE}" }
  end

  # The test cache is the shared tmp/cache: only this test's keys go.
  def forget
    WhatsappCache.store.delete(WhatsappChatList.key(INSTANCE))
    WhatsappCache.store.delete(WhatsappChatList.news_key(INSTANCE))
  end
end
