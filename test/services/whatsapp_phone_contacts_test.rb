# frozen_string_literal: true

require 'test_helper'
require 'minitest/mock'

# Saving a contact to the linked phone (WhatsappPhoneContacts): what is sent
# to the gateway's add-on (doc/evolution/phone-contacts.cjs), its answers in
# words, and the hourly limit. HTTParty.post is stubbed: no request leaves.
class WhatsappPhoneContactsTest < ActiveSupport::TestCase
  Response = Struct.new(:code, :parsed_response) do
    def success? = code.between?(200, 299)
  end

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
    "moc:whatsapp:phone-contacts:#{@number.instance}:#{Time.current.utc.strftime('%Y%m%d%H')}"
  end

  def answering(code, body = {})
    calls = []
    post = lambda do |url, **opts|
      calls << [url, opts]
      Response.new(code, body)
    end
    HTTParty.stub(:post, post) { yield calls }
  end

  test 'sends the linked number, the contact and its first name, with the gateway key' do
    answering(200, { 'saved' => true }) do |calls|
      assert WhatsappPhoneContacts.save!(@number, phone: '923004445555', name: 'Ali Raza')
      url, opts = calls.first
      assert_equal 'http://contacts.test/phone-contacts', url
      assert_equal 'k-test', opts[:headers]['apikey']
      assert_equal({ 'owner' => '923001112222', 'jid' => '923004445555@s.whatsapp.net', 'fullName' => 'Ali Raza',
                     'firstName' => 'Ali' }, JSON.parse(opts[:body]))
    end
  end

  test 'the add-on’s refusals come back in words' do
    answering(409, { 'error' => 'not connected' }) do
      error = assert_raises(WhatsappPhoneContacts::Error) { WhatsappPhoneContacts.save!(@number, phone: '923004445555', name: 'A') }
      assert_equal 'The phone of “Main number” is not connected to WhatsApp right now.', error.message
    end
    answering(502, { 'error' => 'app state key not present' }) do
      error = assert_raises(WhatsappPhoneContacts::Error) { WhatsappPhoneContacts.save!(@number, phone: '923004445555', name: 'A') }
      assert_equal 'WhatsApp did not save it to the phone. Try again in a minute.', error.message
    end
    HTTParty.stub(:post, ->(*) { raise Errno::ECONNREFUSED }) do
      error = assert_raises(WhatsappPhoneContacts::Error) { WhatsappPhoneContacts.save!(@number, phone: '923004445555', name: 'A') }
      assert_match(/could not save it to the phone just now/, error.message)
    end
  end

  test 'at most 30 an hour for a number' do
    answering(200) do |calls|
      WhatsappPhoneContacts::PER_HOUR.times { WhatsappPhoneContacts.save!(@number, phone: '923004445555', name: 'A') }
      error = assert_raises(WhatsappPhoneContacts::Error) { WhatsappPhoneContacts.save!(@number, phone: '923004445555', name: 'A') }
      assert_match(/At most 30 contacts an hour/, error.message)
      assert_equal 30, calls.size
    end
  end

  test 'not offered for an official number, an unlinked one, or without the add-on' do
    cloud = WhatsappNumber.new(provider: 'cloud', label: 'Official')
    refute WhatsappPhoneContacts.available?(cloud)
    assert WhatsappPhoneContacts.available?(@number)

    @number.update_columns(phone: nil)
    EvolutionApi.stub(:cached_instances, {}) do
      error = assert_raises(WhatsappPhoneContacts::Error) { WhatsappPhoneContacts.save!(@number, phone: '923004445555', name: 'A') }
      assert_equal '“Main number” is not linked to a phone right now.', error.message
    end

    ENV.delete('EVOLUTION_CONTACTS_URL')
    refute WhatsappPhoneContacts.available?(@number)
  end
end
