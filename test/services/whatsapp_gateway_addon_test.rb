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
  end
end
