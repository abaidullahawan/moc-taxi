# frozen_string_literal: true

require 'test_helper'

# WhatsappInbox.chats: how the dock's chat list names each chat.
class WhatsappInboxTest < ActiveSupport::TestCase
  GROUP = '120363425547252555@g.us'

  # One entry of Evolution 2.3.7's findChats, as on the live gateway on
  # 2026-12-11: pushName is the group's subject (its Chat record's name),
  # while the group's Contact record and the last message carry the pushName
  # of whoever wrote last.
  def group_chat(subject:, last_sender: 'Mian Haris')
    { 'remoteJid' => GROUP, 'pushName' => subject, 'unreadCount' => 1,
      'lastMessage' => { 'key' => { 'id' => 'A1', 'remoteJid' => GROUP, 'fromMe' => false,
                                    'participant' => '923001234567@s.whatsapp.net' },
                         'pushName' => last_sender, 'messageType' => 'conversation',
                         'message' => { 'conversation' => 'Studio & 2 bed available' },
                         'messageTimestamp' => 1_796_801_859 } }
  end

  test 'a group keeps its own name, not the name of whoever wrote last' do
    contacts = [{ 'remoteJid' => GROUP, 'pushName' => 'Mian Haris' }]

    chat = WhatsappInbox.chats([group_chat(subject: 'DHA Airbnb Homes')], contacts).first

    assert_equal 'DHA Airbnb Homes', chat[:name]
    assert chat[:group]
    assert_not chat[:unknown]
  end

  test 'a group with no subject is called Group, never a member' do
    chat = WhatsappInbox.chats([group_chat(subject: nil)], [{ 'remoteJid' => GROUP, 'pushName' => 'Mian Haris' }]).first

    assert_equal 'Group', chat[:name]
    assert chat[:unknown]
  end

  def person_chat(jid, push_name: 'Bilal')
    { 'remoteJid' => jid, 'pushName' => nil,
      'lastMessage' => { 'key' => { 'id' => 'B1', 'remoteJid' => jid, 'fromMe' => false }, 'pushName' => push_name,
                         'messageType' => 'conversation', 'message' => { 'conversation' => 'hi' },
                         'messageTimestamp' => 1_796_801_859 } }
  end

  # As WhatsApp lists a number nobody saved: the number, with the name they
  # gave themselves beside it (2026-12-14, asked for from the phone app).
  test 'a number not in the CRM is titled by its number, its WhatsApp name beside it' do
    jid = '923001234567@s.whatsapp.net'

    chat = WhatsappInbox.chats([person_chat(jid)]).first
    assert_equal '+923001234567', chat[:name]
    assert_equal 'Bilal', chat[:push_name]
    assert_not chat[:unknown]

    chat = WhatsappInbox.chats([person_chat(jid)], [{ 'remoteJid' => jid, 'pushName' => 'Bilal K' }]).first
    assert_equal '+923001234567', chat[:name]
    assert_equal 'Bilal K', chat[:push_name]
  end

  test 'a number in the CRM is titled by the name the company saved' do
    jid = '923001234567@s.whatsapp.net'

    chat = WhatsappInbox.chats([person_chat(jid)], crm_names: { '3001234567' => 'Bilal Khan (DHA)' }).first

    assert_equal 'Bilal Khan (DHA)', chat[:name]
    assert_equal 'Bilal', chat[:push_name]
  end

  test 'a chat with no number keeps its WhatsApp name as the title' do
    chat = WhatsappInbox.chats([person_chat('180058012345678@lid')]).first

    assert_equal 'Bilal', chat[:name]
    assert_nil chat[:push_name]
    assert_nil chat[:phone]
  end

  test 'a number with no WhatsApp name either is unknown' do
    chat = WhatsappInbox.chats([person_chat('923001234567@s.whatsapp.net', push_name: '923001234567')]).first

    assert_equal '+923001234567', chat[:name]
    assert_nil chat[:push_name]
    assert chat[:unknown]
  end

  # ── edits ──────────────────────────────────────────────────────────────
  CHAT_LID = '60534024073280@lid'

  def proto_field(field, bytes)
    bytes = bytes.b
    [(field << 3) | 2].pack('w').b + proto_len(bytes.bytesize) + bytes
  end

  def proto_len(n)
    out = +''.b
    loop do
      byte = n & 0x7f
      n >>= 7
      out << (n.zero? ? byte : byte | 0x80).chr
      break if n.zero?
    end
    out
  end

  # An edit as WhatsApp sends it now (secretEncryptedMessage, MESSAGE_EDIT):
  # the new message encrypted with the original's messageSecret.
  def encrypted_edit(original_id, secret, sender, text, id: 'EDIT1', at: 1_796_801_900)
    edited = proto_field(12, "#{proto_field(1, proto_field(1, sender) + proto_field(3, original_id))}\x10\x0E".b +
                             proto_field(14, proto_field(6, proto_field(1, text))))
    key = OpenSSL::KDF.hkdf(secret, salt: '', info: original_id + sender + sender + 'Message Edit', length: 32, hash: 'SHA256')
    cipher = OpenSSL::Cipher.new('aes-256-gcm').encrypt
    iv = SecureRandom.random_bytes(12)
    cipher.key = key
    cipher.iv = iv
    cipher.auth_data = ''
    payload = cipher.update(edited) + cipher.final + cipher.auth_tag
    { 'key' => { 'id' => id, 'remoteJid' => CHAT_LID, 'fromMe' => false }, 'messageType' => 'secretEncryptedMessage',
      'messageTimestamp' => at,
      'message' => { 'secretEncryptedMessage' => {
        'encIv' => Base64.strict_encode64(iv), 'encPayload' => Base64.strict_encode64(payload), 'secretEncType' => 2,
        'targetMessageKey' => { 'id' => original_id, 'fromMe' => false, 'remoteJid' => CHAT_LID }
      } } }
  end

  def original(id, text, secret: nil)
    { 'key' => { 'id' => id, 'remoteJid' => CHAT_LID, 'remoteJidAlt' => '60330057011@s.whatsapp.net', 'fromMe' => false },
      'messageType' => 'conversation', 'messageTimestamp' => 1_796_801_859,
      'message' => { 'conversation' => text,
                     'messageContextInfo' => ({ 'messageSecret' => Base64.strict_encode64(secret) } if secret) }.compact }
  end

  # 2026-12-14: edits showed as extra bubbles reading "Secretencrypted".
  test 'an edit is no bubble of its own: the original shows the new text, marked edited' do
    secret = SecureRandom.random_bytes(32)
    raw = [original('ORIG1', 'our plasure', secret: secret), encrypted_edit('ORIG1', secret, CHAT_LID, 'Our pleasure')]

    thread = WhatsappInbox.messages(raw)

    assert_equal [['ORIG1', 'Our pleasure', true]], thread.map { |m| m.values_at(:id, :text, :edited) }
  end

  test 'the newest of several edits wins' do
    secret = SecureRandom.random_bytes(32)
    raw = [original('ORIG1', 'our plasure', secret: secret),
           encrypted_edit('ORIG1', secret, CHAT_LID, 'Our pleasure!', id: 'E2', at: 1_796_801_990),
           encrypted_edit('ORIG1', secret, CHAT_LID, 'Our pleasure', id: 'E1', at: 1_796_801_900)]

    assert_equal ['Our pleasure!'], WhatsappInbox.messages(raw).map { |m| m[:text] }
  end

  test 'an edit that cannot be read leaves the old text, still marked edited' do
    secret = SecureRandom.random_bytes(32)
    # The original was stored without its secret (sent through Evolution).
    raw = [original('ORIG1', 'our plasure'), encrypted_edit('ORIG1', secret, CHAT_LID, 'Our pleasure')]

    assert_equal [['our plasure', true]], WhatsappInbox.messages(raw).map { |m| m.values_at(:text, :edited) }
  end

  test 'an older plain edit (protocolMessage) applies too, and never shows as a bubble' do
    edit = { 'key' => { 'id' => 'E1', 'remoteJid' => CHAT_LID, 'fromMe' => false }, 'messageType' => 'editedMessage',
             'messageTimestamp' => 1_796_801_900,
             'message' => { 'editedMessage' => { 'message' => { 'protocolMessage' => {
               'key' => { 'id' => 'ORIG1' }, 'type' => 14, 'editedMessage' => { 'conversation' => 'Our pleasure' }
             } } } } }

    assert_equal [['Our pleasure', true]], WhatsappInbox.messages([original('ORIG1', 'our plasure'), edit]).map { |m| m.values_at(:text, :edited) }
    assert_nil WhatsappInbox.message(edit)
  end

  test 'a chat whose last message is an edit previews it as an edit' do
    secret = SecureRandom.random_bytes(32)
    chat = WhatsappInbox.chats([{ 'remoteJid' => CHAT_LID, 'lastMessage' => encrypted_edit('ORIG1', secret, CHAT_LID, 'x') }]).first

    assert_equal '✏️ Message edited', chat[:preview]
  end

  test 'groups lists every group by subject, alphabetically' do
    list = WhatsappInbox.groups([
      { 'id' => GROUP, 'subject' => 'Drivers', 'size' => 12, 'pictureUrl' => 'https://pps.whatsapp.net/x.jpg' },
      { 'id' => '120363000000000001@g.us', 'subject' => 'adil Trip Medinah', 'size' => 3 },
      { 'id' => '923001234567@s.whatsapp.net', 'subject' => 'not a group' }
    ])

    assert_equal ['adil Trip Medinah', 'Drivers'], list.map { |g| g[:name] }
    assert(list.all? { |g| g[:group] })
    assert_equal 12, list.last[:size]
  end
end
