# frozen_string_literal: true

require 'test_helper'

# WhatsappGroupNames: groups Evolution's chat list has no name for.
class WhatsappGroupNamesTest < ActiveSupport::TestCase
  INSTANCE = 'mocpos-group-names-test'
  NAMED = '120363000000000001@g.us'
  UNNAMED = '120363000000000002@g.us'
  GONE = '120363000000000003@g.us'

  setup do
    FakeEvolution.start!
    FakeEvolution.link(INSTANCE, phone: '923001112222')
    FakeEvolution.groups[INSTANCE] << { 'id' => UNNAMED, 'subject' => 'Drivers Group', 'size' => 24 }
    @gateway = EvolutionApi.new(INSTANCE)
    forget
  end

  teardown do
    forget
    FakeEvolution.stop!
  end

  def raw_chat(jid, name)
    { 'remoteJid' => jid, 'pushName' => name }
  end

  test 'a group the list gives no name, or only digits, is asked of WhatsApp' do
    raw = [raw_chat(NAMED, 'Ride Sufyan'), raw_chat(UNNAMED, nil), raw_chat(GONE, '120363000000000003')]
    assert_equal [UNNAMED, GONE], WhatsappInbox.unnamed_groups(raw)

    names = WhatsappGroupNames.for(@gateway, WhatsappInbox.unnamed_groups(raw))
    assert_equal({ UNNAMED => 'Drivers Group' }, names)
    chats = WhatsappInbox.chats(raw, group_names: names).to_h { |c| [c[:jid], c[:name]] }
    assert_equal({ NAMED => 'Ride Sufyan', UNNAMED => 'Drivers Group', GONE => 'Group' }, chats)
  end

  test 'names are kept: the next load asks nobody' do
    WhatsappGroupNames.for(@gateway, [UNNAMED, GONE])
    FakeEvolution.calls.clear
    assert_equal({ UNNAMED => 'Drivers Group' }, WhatsappGroupNames.for(@gateway, [UNNAMED, GONE]))
    assert_empty FakeEvolution.calls, 'a found name for a day, a miss for an hour'
  end

  test 'the Groups list names them too' do
    WhatsappGroupNames.remember(INSTANCE, [{ 'id' => GONE, 'subject' => 'Umrah Bookings' }])
    assert_equal({ GONE => 'Umrah Bookings' }, WhatsappGroupNames.for(@gateway, [GONE]))
    assert_empty FakeEvolution.calls
  end

  test 'a renamed group goes by its name now, not the one Evolution kept' do
    FakeEvolution.groups[INSTANCE] << { 'id' => NAMED, 'subject' => '18 December trip detail ride', 'size' => 6 }
    raw = [raw_chat(NAMED, '10 December trip detail ride'), raw_chat(UNNAMED, nil)]
    assert_equal [UNNAMED, NAMED], WhatsappInbox.group_jids(raw), 'the unnamed ones are asked first'

    names = WhatsappGroupNames.for(@gateway, WhatsappInbox.group_jids(raw))
    chats = WhatsappInbox.chats(raw, group_names: names).to_h { |c| [c[:jid], c[:name]] }
    assert_equal({ NAMED => '18 December trip detail ride', UNNAMED => 'Drivers Group' }, chats)
  end

  test 'a group WhatsApp will not describe keeps the name Evolution has' do
    raw = [raw_chat(GONE, 'Old Umrah Group')]
    names = WhatsappGroupNames.for(@gateway, WhatsappInbox.group_jids(raw))
    assert_equal({ GONE => 'Old Umrah Group' }, WhatsappInbox.chats(raw, group_names: names).to_h { |c| [c[:jid], c[:name]] })
  end

  test 'a rename on the webhook is kept at once' do
    WhatsappGroupNames.changed(INSTANCE, 'event' => 'groups.update',
                                         'data' => [{ 'id' => NAMED, 'subject' => '19 December Ride details' },
                                                    { 'id' => UNNAMED, 'desc' => 'no subject: nothing to keep' }])
    WhatsappGroupNames.changed(INSTANCE, 'event' => 'messages.upsert', 'data' => [{ 'id' => GONE, 'subject' => 'x' }])
    assert_equal({ NAMED => '19 December Ride details' }, WhatsappGroupNames.cached(INSTANCE, [NAMED, UNNAMED, GONE]))
    assert_equal({ NAMED => '19 December Ride details' }, WhatsappGroupNames.for(@gateway, [NAMED]))
    assert_empty FakeEvolution.calls
  end

  test 'only so many are asked in one load' do
    jids = Array.new(WhatsappGroupNames::LOOKUPS + 3) { |i| format('1203630000000001%02d@g.us', i) }
    WhatsappGroupNames.for(@gateway, jids)
    asked = FakeEvolution.calls.count { |_, path| path.start_with?("/group/findGroupInfos/#{INSTANCE}") }
    assert_equal WhatsappGroupNames::LOOKUPS, asked
  ensure
    jids.each { |jid| WhatsappCache.store.delete(WhatsappGroupNames.key(INSTANCE, jid)) }
  end

  private

  def forget
    [NAMED, UNNAMED, GONE].each { |jid| WhatsappCache.store.delete(WhatsappGroupNames.key(INSTANCE, jid)) }
  end
end
