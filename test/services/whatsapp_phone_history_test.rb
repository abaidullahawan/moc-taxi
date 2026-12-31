# frozen_string_literal: true

require 'test_helper'
require 'minitest/mock'

# Asking the linked phone for older messages (WhatsappPhoneHistory): what goes
# to the gateway's add-on, its answers, and the hourly limit. HTTParty is
# stubbed: no request leaves.
class WhatsappPhoneHistoryTest < ActiveSupport::TestCase
  Response = Struct.new(:code, :parsed_response) do
    def success? = code.between?(200, 299)
  end

  OLDEST = { 'key' => { 'id' => 'OLD1', 'remoteJid' => '180055512345678@lid', 'fromMe' => true, 'remoteJidAlt' => 'x' },
             'messageTimestamp' => 1_789_200_000 }.freeze

  setup do
    @saved_env = ENV.to_h.slice('EVOLUTION_CONTACTS_URL', 'EVOLUTION_API_KEY')
    ENV['EVOLUTION_CONTACTS_URL'] = 'http://contacts.test/'
    ENV['EVOLUTION_API_KEY'] = 'k-test'
    @number = WhatsappNumber.for_company('test').first
    @number.update_columns(phone: '923001112222')
    Sidekiq.redis { |r| r.del(hour_key) }
  end

  teardown do
    Sidekiq.redis { |r| r.del(hour_key) }
    %w[EVOLUTION_CONTACTS_URL EVOLUTION_API_KEY].each { |k| ENV.delete(k) }
    @saved_env.each { |k, v| ENV[k] = v }
  end

  def hour_key
    "moc:whatsapp:phone-history:#{@number.instance}:#{Time.current.utc.strftime('%Y%m%d%H')}"
  end

  test 'asks for the messages before the oldest one held' do
    calls = []
    HTTParty.stub(:post, ->(url, **opts) { calls << [url, opts] && Response.new(202, { 'request' => '3EB0AA' }) }) do
      assert_equal '3EB0AA', WhatsappPhoneHistory.ask!(@number, OLDEST)
      WhatsappPhoneHistory.ask!(@number, OLDEST, alt: '923004445555@s.whatsapp.net')
    end
    assert_equal '923004445555@s.whatsapp.net', JSON.parse(calls.last.last[:body])['alt']
    url, opts = calls.first
    assert_equal ['http://contacts.test/chat-history', 'k-test'], [url, opts[:headers]['apikey']]
    assert_equal({ 'owner' => '923001112222', 'count' => 50, 'timestamp' => 1_789_200_000,
                   'key' => { 'id' => 'OLD1', 'remoteJid' => '180055512345678@lid', 'fromMe' => true } }, JSON.parse(opts[:body]))
  end

  test 'the answer: waiting, arrived, or lost when the gateway was restarted' do
    reply = nil
    HTTParty.stub(:get, ->(*, **) { reply }) do
      reply = Response.new(200, { 'state' => 'waiting' })
      assert_equal({ state: 'waiting' }, WhatsappPhoneHistory.answer(@number, '3EB0AA'))
      reply = Response.new(200, { 'state' => 'arrived', 'messages' => 50, 'more' => false })
      assert_equal({ state: 'arrived', messages: 50, more: false }, WhatsappPhoneHistory.answer(@number, '3EB0AA'))
      reply = Response.new(404, {})
      assert_equal({ state: 'lost' }, WhatsappPhoneHistory.answer(@number, '3EB0AA'))
    end
    assert_equal({ state: 'lost' }, WhatsappPhoneHistory.answer(@number, '../x'), 'never sent on')
  end

  test 'refusals come back in words' do
    { 409 => /not connected to WhatsApp right now/, 404 => /needs its add-on updated/, 502 => /did not take the request/ }.each do |code, words|
      HTTParty.stub(:post, ->(*, **) { Response.new(code, { 'error' => 'x' }) }) do
        assert_match words, assert_raises(WhatsappPhoneHistory::Error) { WhatsappPhoneHistory.ask!(@number, OLDEST) }.message
      end
    end
    HTTParty.stub(:post, ->(*, **) { raise Errno::ECONNREFUSED }) do
      assert_match(/gateway did not answer/, assert_raises(WhatsappPhoneHistory::Error) { WhatsappPhoneHistory.ask!(@number, OLDEST) }.message)
    end
  end

  test 'not without the add-on, nor past the hourly limit' do
    Sidekiq.redis { |r| r.set(hour_key, WhatsappPhoneHistory::PER_HOUR) }
    assert_match(/too often this hour/, assert_raises(WhatsappPhoneHistory::Error) { WhatsappPhoneHistory.ask!(@number, OLDEST) }.message)
    ENV.delete('EVOLUTION_CONTACTS_URL')
    refute WhatsappPhoneHistory.available?(@number)
    assert_raises(WhatsappPhoneHistory::Error) { WhatsappPhoneHistory.ask!(@number, OLDEST) }
  end
end
