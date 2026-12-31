# frozen_string_literal: true

require 'test_helper'
require 'open3'
require 'socket'

# The gateway add-on's /chat-history (doc/evolution/phone-contacts.cjs), run
# in Node against a stand-in for Baileys: nothing reaches WhatsApp.
class WhatsappGatewayAddonTest < ActiveSupport::TestCase
  test 'asks the phone once for a chat’s older messages and reports its answer' do
    skip 'node is not installed' unless system('node', '--version', out: File::NULL, err: File::NULL)

    port = TCPServer.open('127.0.0.1', 0) { |s| s.addr[1] }
    json, err, status = Open3.capture3('node', Rails.root.join('test/support/gateway_addon/chat_history_check.cjs').to_s,
                                       Rails.root.join('doc/evolution/phone-contacts.cjs').to_s, port.to_s)
    assert status.success?, err
    out = JSON.parse(json)

    assert_equal [401, 409, 422], out.values_at('unauthorised', 'other_owner', 'bad_key')
    assert_equal [202, { 'request' => 'REQ1' }], out['asked']
    assert_equal out['asked'], out['asked_again'], 'one request while it waits'
    key = { 'remoteJid' => '923004445555@s.whatsapp.net', 'id' => 'OLD1', 'fromMe' => false }
    assert_equal [[50, key, 1_789_200_000_000]], out['sent'], 'at most 50, the time in milliseconds'
    assert_equal [200, { 'state' => 'waiting' }], out['waiting']
    assert_equal [200, { 'state' => 'arrived', 'messages' => 2, 'more' => true }], out['arrived']
    assert_equal 404, out['other_number'], 'only for the number that asked'
    assert_equal [200, { 'state' => 'arrived', 'messages' => 1, 'more' => false }], out['last']
    assert_equal 409, out['closed']

    assert_equal({ 'state' => 'waiting' }, out['notice_waits'], 'a notice alone is no answer yet')
    assert_equal({ 'state' => 'arrived', 'messages' => 0, 'more' => true }, out['notice_then_none'], 'the phone did not say it has none left')
    assert_equal({ 'state' => 'arrived', 'messages' => 1, 'more' => true }, out['past_notice'])
    assert_equal [['OLD1', 1_789_200_000_000], ['N1', 1_789_199_900_000], ['N1', 1_789_199_900_000]], out['hops']
    assert_equal [[['923007778888@s.whatsapp.net', 'OLD2', true], ['180055512345678@lid', 'OLD2', true]],
                  { 'state' => 'arrived', 'messages' => 1, 'more' => false }], out['other_address']
    assert_equal [5, { 'state' => 'arrived', 'messages' => 0, 'more' => true }], out['only_notices']
  end

  test 'passes on the phone’s call log and calls taken elsewhere' do
    skip 'node is not installed' unless system('node', '--version', out: File::NULL, err: File::NULL)

    json, err, status = Open3.capture3('node', Rails.root.join('test/support/gateway_addon/calls_check.cjs').to_s,
                                       Rails.root.join('doc/evolution/phone-contacts.cjs').to_s)
    assert status.success?, err
    out = JSON.parse(json)

    assert_empty out['other'], 'only the number whose phone told'
    assert_equal 4, out['logged'], 'the gateway’s own log still has it all'
    assert(out['got'].all? { |e| e['status'] == 'moc' })
    calls = out['got'].select { |e| e['kind'] == 'calls' }.flat_map { |e| e['records'] }.index_by { |c| c['id'] }
    assert_equal %w[00A0DCAA80F0 00B0DCAA80F0 00C0DCAA80F0], calls.keys.sort
    assert_equal [false, true, '923004445555', 151, 0], calls['00A0DCAA80F0'].values_at('from_me', 'video', 'phone', 'duration', 'result')
    assert_equal [true, '923007778888', 2], calls['00B0DCAA80F0'].values_at('from_me', 'phone', 'result'), 'who called is by who started it'
    assert_equal [false, '923005556666', 4, 1_791_000_000], calls['00C0DCAA80F0'].values_at('from_me', 'phone', 'result', 'at')
    assert_equal ['E1'], out['got'].select { |e| e['kind'] == 'elsewhere' }.pluck('id')
  end
end
