# frozen_string_literal: true

require 'test_helper'

# Replies, reactions, deletes, locations, contact cards and "Message
# privately" in the WhatsApp dock (WhatsappInbox, WhatsappLive), from
# Evolution's own records.
class WhatsappQuickWinsTest < ActiveSupport::TestCase
  GROUP = '120363000000000001@g.us'
  CHAT = '923001234567@s.whatsapp.net'
  OWN = '923009998888@s.whatsapp.net'

  def record(id, jid, message, at:, from_me: false, participant: nil, participant_alt: nil, **extra)
    key = { 'id' => id, 'remoteJid' => jid, 'fromMe' => from_me }
    key['participant'] = participant if participant
    key['participantAlt'] = participant_alt if participant_alt
    { 'key' => key, 'message' => message, 'messageTimestamp' => at, 'messageType' => message.keys.first }.merge(extra)
  end

  def reaction(id, target, emoji, at:, from_me: false, participant: nil)
    record(id, GROUP, { 'reactionMessage' => { 'key' => { 'id' => target }, 'text' => emoji } },
           at: at, from_me: from_me, participant: participant)
  end

  test 'a reply carries the message it quotes, named as ours or by its author' do
    ours = record('R1', CHAT, { 'conversation' => 'yes' }, at: 10,
                              'contextInfo' => { 'stanzaId' => 'O1', 'participant' => OWN, 'quotedMessage' => { 'conversation' => 'price?' } })
    theirs = record('R2', GROUP, { 'extendedTextMessage' => { 'text' => 'ok',
                                                              'contextInfo' => { 'stanzaId' => 'O2', 'participant' => '277001@lid',
                                                                                 'quotedMessage' => { 'imageMessage' => { 'caption' => 'Plot' } } } } },
                    at: 11, participant: '288001@lid')
    list = WhatsappInbox.messages([ours, theirs], own_jids: [OWN], people: { '277001@lid' => 'Bilal' })

    assert_equal({ id: 'O1', text: 'price?', from_me: true }, list[0][:quote])
    assert_equal({ id: 'O2', text: '📷 Plot', kind: 'image', from_me: false, author: 'Bilal' }, list[1][:quote])
  end

  test 'a quoted author is among the people to name' do
    raw = record('R3', GROUP, { 'extendedTextMessage' => { 'text' => 'ok', 'contextInfo' => {
                   'stanzaId' => 'O3', 'participant' => '277001@lid', 'quotedMessage' => { 'conversation' => 'hi' } } } },
                 at: 1, participant: '288001@lid')
    assert_includes WhatsappMentions.jids([raw]), '277001@lid'
  end

  test 'reactions gather on their message, newest per person; an empty one takes it back' do
    target = record('T1', GROUP, { 'conversation' => 'Meeting at 5' }, at: 1, participant: '1@lid')
    raws = [target,
            reaction('X1', 'T1', '👍', at: 2, from_me: true),
            reaction('X2', 'T1', '👍', at: 3, participant: '2@lid'),
            reaction('X3', 'T1', '❤️', at: 4, participant: '3@lid'),
            reaction('X4', 'T1', '😂', at: 5, participant: '4@lid'),
            reaction('X5', 'T1', '', at: 6, participant: '4@lid')]
    list = WhatsappInbox.messages(raws)

    assert_equal 1, list.size, 'reactions are not bubbles'
    assert_equal [{ emoji: '👍', count: 2, mine: true }, { emoji: '❤️', count: 1, mine: false }], list[0][:reactions]
  end

  test 'a message deleted for everyone is marked, keeps its text and its real tick' do
    gone = record('D1', CHAT, { 'conversation' => 'wrong number' }, at: 1, from_me: true,
                                                                    'MessageUpdate' => [{ 'status' => 'DELIVERY_ACK' }, { 'status' => 'DELETED' }])
    revoked = record('D2', CHAT, { 'conversation' => 'oops' }, at: 2)
    revoke = record('P1', CHAT, { 'protocolMessage' => { 'type' => 'REVOKE', 'key' => { 'id' => 'D2' } } }, at: 3)
    list = WhatsappInbox.messages([gone, revoked, revoke])

    assert_equal %w[D1 D2], list.map { |m| m[:id] }
    assert list.all? { |m| m[:deleted] }
    assert_equal 'delivered', list[0][:status]
    assert_equal 'wrong number', list[0][:text]
  end

  test 'a location has its coordinates and reads by its name' do
    m = WhatsappInbox.message(record('L1', CHAT, { 'locationMessage' => {
                                       'degreesLatitude' => 31.52, 'degreesLongitude' => 74.35, 'name' => 'Office', 'address' => 'Gulberg' } }, at: 1))
    assert_equal({ lat: 31.52, lng: 74.35, name: 'Office', address: 'Gulberg', live: false }, m[:location])
    assert_equal '📍 Office', m[:text]
  end

  test 'a contact card gives each number, international from waid or a + number only' do
    vcard = ->(name, tel) { "BEGIN:VCARD\nVERSION:3.0\nFN:#{name}\n#{tel}\nEND:VCARD" }
    m = WhatsappInbox.message(record('C1', CHAT, { 'contactsArrayMessage' => { 'contacts' => [
                                       { 'displayName' => 'Bilal', 'vcard' => vcard.call('Bilal', 'item1.TEL;waid=923331112222:+92 333 1112222') },
                                       { 'displayName' => 'Sana', 'vcard' => vcard.call('Sana', 'TEL;type=CELL:+44 7700 900123') },
                                       { 'displayName' => 'Local', 'vcard' => vcard.call('Local', 'TEL:0300 1234567') }
                                     ] } }, at: 1))
    assert_equal [{ name: 'Bilal', number: '+92 333 1112222', phone: '923331112222' },
                  { name: 'Sana', number: '+44 7700 900123', phone: '447700900123' },
                  { name: 'Local', number: '0300 1234567' }], m[:contacts]
  end

  test 'a group message says where to write its sender privately: their number, else their LID' do
    with_phone = record('G1', GROUP, { 'conversation' => 'hi' }, at: 1, participant: '255001@lid', participant_alt: '923331112222@s.whatsapp.net')
    lid_only = record('G2', GROUP, { 'conversation' => 'hi' }, at: 2, participant: '255002@lid')
    mine = record('G3', GROUP, { 'conversation' => 'hi' }, at: 3, from_me: true)
    a, b, c = WhatsappInbox.messages([with_phone, lid_only, mine])

    assert_equal ['923331112222@s.whatsapp.net', '255001@lid'], [a[:sender], a[:participant]]
    assert_equal '255002@lid', b[:sender]
    assert_nil c[:sender]
    assert_nil WhatsappInbox.message(record('P', CHAT, { 'conversation' => 'x' }, at: 1))[:sender]
  end

  test 'a reaction, edit or delete arriving live asks the open thread to reload' do
    upsert = { 'event' => 'messages.upsert', 'instance' => 'mocpos-x',
               'data' => reaction('X9', 'T1', '👍', at: 9, participant: '2@lid') }
    assert_equal [{ type: 'changed', jids: [GROUP], id: 'T1' }], WhatsappLive.event_for(upsert)

    deleted = { 'event' => 'messages.delete', 'instance' => 'mocpos-x',
                'data' => { 'id' => 'D1', 'remoteJid' => CHAT, 'fromMe' => false } }
    assert_equal [{ type: 'changed', jids: [CHAT], id: 'D1' }], WhatsappLive.event_for(deleted)

    assert_includes WhatsappLive::EVENTS, 'MESSAGES_DELETE'
  end

  test 'EvolutionApi sends a quoted reply and a reaction as Evolution takes them' do
    FakeEvolution.start!
    FakeEvolution.link('mocpos-quick', phone: '923001112222')
    api = EvolutionApi.new('mocpos-quick')
    quoted = { key: { id: 'O1', remoteJid: CHAT, fromMe: false }, message: { conversation: 'price?' } }
    api.send_text(number: CHAT, text: 'Rs 5 lakh', quoted: quoted)
    api.react({ id: 'O1', remoteJid: CHAT, fromMe: false }, '👍')

    assert_equal 'price?', FakeEvolution.sent_texts.last.dig('quoted', 'message', 'conversation')
    assert_equal 'O1', FakeEvolution.sent_texts.last.dig('quoted', 'key', 'id')
    assert_equal({ 'key' => { 'id' => 'O1', 'remoteJid' => CHAT, 'fromMe' => false }, 'reaction' => '👍' }, FakeEvolution.reactions_sent.last)
  ensure
    FakeEvolution.stop!
  end
end
