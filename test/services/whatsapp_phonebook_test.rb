# frozen_string_literal: true

require 'test_helper'

# WhatsappPhonebook: the names saved in the linked phone, from Evolution's
# contacts.upsert webhook, and where the dock shows them.
class WhatsappPhonebookTest < ActiveSupport::TestCase
  INSTANCE = 'mocpos-phonebook-test'
  JID = '923001234567@s.whatsapp.net'
  LID = '180058012345678@lid'

  setup { WhatsappPhonebook.forget(INSTANCE) }
  teardown { WhatsappPhonebook.forget(INSTANCE) }

  def contacts(*pairs)
    WhatsappPhonebook.changed(INSTANCE, 'event' => 'contacts.upsert',
                                        'data' => pairs.map { |jid, name| { 'remoteJid' => jid, 'pushName' => name } })
  end

  def said(jid: JID, name: 'cool_boy_77', from_me: false, **key)
    { 'key' => { 'id' => 'M1', 'remoteJid' => jid, 'fromMe' => from_me }.merge(key.transform_keys(&:to_s)), 'pushName' => name,
      'messageType' => 'conversation', 'message' => { 'conversation' => 'hi' }, 'messageTimestamp' => 1_796_801_859 }
  end

  def names = WhatsappPhonebook.names(INSTANCE)

  test 'a contact saved, renamed and removed on the phone' do
    contacts([JID, 'Ali Plumber'])
    assert_equal({ JID => 'Ali Plumber' }, names)

    contacts([JID, 'Ali Plumber DHA'])
    assert_equal({ JID => 'Ali Plumber DHA' }, names)

    contacts([JID, '923001234567']) # Evolution's stand-in for no name
    assert_empty names
  end

  test 'a message never changes a saved name' do
    contacts([JID, 'Ali Plumber'])
    WhatsappPhonebook.changed(INSTANCE, 'event' => 'contacts.upsert', 'data' => { 'remoteJid' => JID, 'pushName' => 'cool_boy_77' })
    WhatsappPhonebook.changed(INSTANCE, 'event' => 'messages.upsert', 'data' => said)

    assert_equal({ JID => 'Ali Plumber' }, names)
  end

  test 'at linking, usernames in the lists are told from saved names, whichever comes first' do
    other = '923007654321@s.whatsapp.net'
    unsaved = '923009998887@s.whatsapp.net'
    contacts([JID, 'Ali Plumber'], [other, 'zara_official'])
    contacts([JID, 'cool_boy_77'], [other, 'Zara Office'], [unsaved, 'Bilal'])
    WhatsappPhonebook.note_own(INSTANCE, [said, said(jid: other, name: 'zara_official'), said(jid: unsaved, name: 'Bilal')])

    assert_equal({ JID => 'Ali Plumber', other => 'Zara Office' }, names)

    # Still so after they rename themselves.
    WhatsappPhonebook.note_own(INSTANCE, [said(jid: unsaved, name: 'Bilal K')])
    assert_not names.key?(unsaved)
  end

  test 'our own messages, groups and strangers are not in the book' do
    contacts([JID, 'Ali Plumber'], ['120363425547252555@g.us', 'Drivers'], ['status@broadcast', 'x'])
    WhatsappPhonebook.note_own(INSTANCE, [said(name: 'Ali Plumber', from_me: true), said(jid: '923110000000@s.whatsapp.net')])

    assert_equal({ JID => 'Ali Plumber' }, names)
  end

  test 'a chat is titled: CRM name, else saved name, else number' do
    contacts([JID, 'Ali Plumber'])
    raw = { 'remoteJid' => JID, 'pushName' => 'cool_boy_77', 'lastMessage' => said }

    chat = WhatsappInbox.chats([raw], saved_names: names).first
    assert_equal ['Ali Plumber', 'cool_boy_77', '923001234567'], chat.values_at(:name, :push_name, :phone)
    assert_not chat[:crm]
    assert_equal 'Ali (Lead)', WhatsappInbox.chats([raw], saved_names: names, crm_names: { '3001234567' => 'Ali (Lead)' }).first[:name]
    assert_equal '+923001234567', WhatsappInbox.chats([raw]).first[:name]
  end

  test 'a chat under a private LID is titled by the name saved for its number' do
    contacts([JID, 'Ali Plumber'])
    raw = { 'remoteJid' => LID, 'lastMessage' => said(jid: LID, remoteJidAlt: JID) }

    assert_equal 'Ali Plumber', WhatsappInbox.chats([raw], saved_names: names).first[:name]
  end

  test 'a group sender and a mention read as the saved name, live too' do
    contacts([JID, 'Ali Plumber'])
    raw = said(jid: '120363425547252555@g.us', participant: LID, participantAlt: JID)
    event = WhatsappLive.event_for('event' => 'messages.upsert', 'instance' => INSTANCE, 'data' => raw).first

    assert_equal 'Ali Plumber', event[:message][:author]
    assert_equal({ LID => 'Ali Plumber' }, WhatsappMentions.labels([LID], lid_phones: { LID => '923001234567' }, saved: names))
  end

  test 'docks reload for the phone’s contacts, not for a message’s sender' do
    assert_equal [{ type: 'labels' }], WhatsappLive.event_for('event' => 'contacts.upsert', 'data' => [{ 'remoteJid' => JID }])
    assert_empty WhatsappLive.event_for('event' => 'contacts.upsert', 'data' => { 'remoteJid' => JID })
    assert_includes WhatsappLive::EVENTS, 'CONTACTS_UPSERT'
  end
end
