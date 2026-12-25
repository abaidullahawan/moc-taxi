# frozen_string_literal: true

require 'test_helper'

# Album photos (associatedChildMessage) and group senders Evolution names by
# their LID digits.
class WhatsappAlbumsAndSendersTest < ActiveSupport::TestCase
  GROUP = '120363000000000001@g.us'
  LID = '253884157178050@lid'
  PHONE = '923001234567'

  def group_message(message, type:, push_name: '253884157178050', participant: LID, from_me: false)
    { 'key' => { 'id' => SecureRandom.hex(6), 'remoteJid' => GROUP, 'fromMe' => from_me, 'participant' => participant },
      'message' => message, 'messageType' => type, 'messageTimestamp' => 1_765_000_000, 'pushName' => push_name }
  end

  def album_photo(caption: nil)
    image = { 'mimetype' => 'image/jpeg', 'jpegThumbnail' => Base64.strict_encode64("\xFF\xD8thumb".b) }
    image['caption'] = caption if caption
    group_message({ 'associatedChildMessage' => { 'message' => { 'imageMessage' => image } },
                    'messageContextInfo' => {} }, type: 'associatedChildMessage')
  end

  test 'an album photo shows as a photo, not "Associatedchild"' do
    m = WhatsappInbox.message(album_photo(caption: 'Car 3466'))
    assert m[:media]
    assert_equal 'image', m[:kind]
    plain = WhatsappInbox.message(group_message({ 'imageMessage' => { 'caption' => 'Car 3466' } }, type: 'imageMessage'))
    assert_equal plain[:text], m[:text], 'reads as any photo does'
    assert_match %r{\Adata:image/jpeg;base64,}, m[:thumb]
  end

  test "an album's header is not a message of its own" do
    header = group_message({ 'albumMessage' => { 'expectedImageCount' => 3 } }, type: 'albumMessage')
    assert_nil WhatsappInbox.message(header)
  end

  test "a sender whose WhatsApp name is their LID's digits is named by CRM name, number or nothing" do
    raw = group_message({ 'conversation' => 'ok' }, type: 'conversation')
    assert_nil WhatsappInbox.message(raw)[:author], 'the digits are no name'
    assert_equal "+#{PHONE}", WhatsappInbox.message(raw, { LID => "+#{PHONE}" })[:author]
    assert_equal 'Bilal Driver', WhatsappInbox.message(raw, { LID => 'Bilal Driver' })[:author]
  end

  test 'a real WhatsApp name stays, and gives way only to the CRM name' do
    raw = group_message({ 'conversation' => 'ok' }, type: 'conversation', push_name: 'Bilal')
    assert_equal 'Bilal', WhatsappInbox.message(raw)[:author]
    assert_equal 'Bilal', WhatsappInbox.message(raw, { LID => "+#{PHONE}" })[:author]
    assert_equal 'Bilal Driver', WhatsappInbox.message(raw, { LID => 'Bilal Driver' })[:author]
  end

  test "a group's senders are among the people to name; our own messages and chats are not" do
    mine = group_message({ 'conversation' => 'x' }, type: 'conversation', from_me: true)
    chat = { 'key' => { 'remoteJid' => "#{PHONE}@s.whatsapp.net", 'fromMe' => false } }
    beside = group_message({ 'conversation' => 'x' }, type: 'conversation', participant: nil).merge('participant' => LID)
    assert_equal [LID], WhatsappMentions.jids([group_message({ 'conversation' => 'x' }, type: 'conversation'), mine, chat])
    assert_equal LID, WhatsappMentions.sender(beside), 'Evolution may keep the sender beside the key'
  end

  test "an album photo is downloaded from the item itself, which Evolution's lookup cannot unwrap" do
    sent = nil
    gateway = EvolutionApi.allocate
    gateway.instance_variable_set(:@instance, 'mocpos-albums-test')
    gateway.define_singleton_method(:request) { |_verb, _path, body:, **| sent = body; {} }

    gateway.media('ABC123')
    assert_equal({ key: { id: 'ABC123' } }, sent[:message])

    item = { 'key' => { 'id' => 'ABC123', 'remoteJid' => GROUP }, 'message' => { 'imageMessage' => { 'mediaKey' => 'k' } } }
    gateway.media('ABC123', stored: item)
    assert_equal({ key: item['key'], message: item['message'] }, sent[:message])
  end
end
