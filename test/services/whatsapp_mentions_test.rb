# frozen_string_literal: true

require 'test_helper'

# WhatsappMentions: a group's "@<LID digits>" shown as WhatsApp shows it.
class WhatsappMentionsTest < ActiveSupport::TestCase
  INSTANCE = 'mocpos-mentions-test'
  GROUP = '120363000000000001@g.us'
  LID = '232401418637379@lid'
  PHONE = '923001234567'

  teardown { WhatsappCache.store.delete(WhatsappMentions.cache_key(INSTANCE, LID)) }

  # A group message as Evolution stores it: contextInfo beside the message.
  def mention(text = '@232401418637379 please send the car', jids: [LID], nested: false)
    raw = { 'key' => { 'id' => SecureRandom.hex(6), 'remoteJid' => GROUP, 'fromMe' => false,
                       'participant' => '111111111111111@lid' },
            'messageType' => 'extendedTextMessage', 'messageTimestamp' => 1_765_000_000, 'pushName' => 'Driver' }
    if nested # as a webhook's raw message carries it
      raw['message'] = { 'extendedTextMessage' => { 'text' => text, 'contextInfo' => { 'mentionedJid' => jids } } }
    else
      raw['message'] = { 'extendedTextMessage' => { 'text' => text } }
      raw['contextInfo'] = { 'mentionedJid' => jids }
    end
    raw
  end

  test 'a mention reads as the CRM name, else the number, else ~their WhatsApp name' do
    crm = WhatsappMentions.labels([LID], lid_phones: { LID => PHONE }, crm_names: { PHONE.last(10) => 'Bilal Driver' })
    assert_equal({ LID => 'Bilal Driver' }, crm)
    assert_equal({ LID => "+#{PHONE}" }, WhatsappMentions.labels([LID], lid_phones: { LID => PHONE }))
    assert_equal({ LID => '~Bilal' }, WhatsappMentions.labels([LID], names: { LID => 'Bilal' }))
    assert_empty WhatsappMentions.labels([LID]), 'nothing known: the digits stay'
  end

  test 'the thread shows the label in place of the digits' do
    labels = { LID => "+#{PHONE}" }
    m = WhatsappInbox.messages([mention], people: labels).first
    assert_equal "@+#{PHONE} please send the car", m[:text]

    nested = WhatsappInbox.messages([mention(nested: true)], people: labels).first
    assert_equal "@+#{PHONE} please send the car", nested[:text]
  end

  test 'only the mentioned address is replaced, and only whole' do
    text = '@232401418637379 and @2324014186373790 and 232401418637379'
    m = WhatsappInbox.message(mention(text), { LID => 'Bilal' })
    assert_equal '@Bilal and @2324014186373790 and 232401418637379', m[:text]
  end

  test 'a phone mention reads as its CRM name' do
    jid = "#{PHONE}@s.whatsapp.net"
    labels = WhatsappMentions.labels([jid], crm_names: { PHONE.last(10) => 'Asif' })
    m = WhatsappInbox.message(mention("@#{PHONE} ok", jids: [jid]), labels)
    assert_equal '@Asif ok', m[:text]
  end

  test 'numbers beside LIDs are learnt and kept for the other lookups' do
    raws = [
      { 'key' => { 'remoteJid' => GROUP, 'participant' => LID, 'participantAlt' => "#{PHONE}@s.whatsapp.net" } },
      { 'key' => { 'remoteJid' => '999999999999999@lid', 'remoteJidAlt' => '923339999999@s.whatsapp.net' } },
      { 'key' => { 'remoteJid' => '888888888888888@lid' } }
    ]
    assert_equal({ LID => PHONE, '999999999999999@lid' => '923339999999' }, WhatsappMentions.lid_phones(raws))

    WhatsappMentions.remember(INSTANCE, raws.first(1))
    assert_equal PHONE, WhatsappCache.store.read("whatsapp-lid/#{INSTANCE}/#{LID}")
  ensure
    WhatsappCache.store.delete(WhatsappMentions.cache_key(INSTANCE, '999999999999999@lid'))
  end

  test 'a live message is named from what is kept, without the CRM' do
    WhatsappCache.store.write(WhatsappMentions.cache_key(INSTANCE, LID), PHONE)
    event = WhatsappLive.event_for('event' => 'messages.upsert', 'instance' => INSTANCE, 'data' => mention(nested: true)).first
    assert_equal "@+#{PHONE} please send the car", event[:message][:text]
  end

  test 'the chat list preview is named too' do
    raw_chat = { 'remoteJid' => GROUP, 'pushName' => 'Drivers', 'lastMessage' => mention }
    chat = WhatsappInbox.chats([raw_chat], people: { LID => 'Bilal' }).first
    assert_equal '@Bilal please send the car', chat[:preview]
  end
end
