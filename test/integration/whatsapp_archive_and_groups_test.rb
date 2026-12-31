# frozen_string_literal: true

require 'test_helper'

# Two things the chat list gained on 2026-12-14, asked for from the phone app:
#
#   * Archive (WhatsappChatsController#archive, WhatsappArchivedChat): a chat moves
#     under "Archived" in the dock, and is archived on the phone too;
#   * the "Groups" filter (#groups): every group the number is in, not only
#     the groups among the latest chats;
#   * the WhatsApp Business app's labels (#label, WhatsappLabels): shown on
#     each chat, a filter chip each, and put on / off from the dock.
#
# The gateway is FakeEvolution. Not transactional, for the same reason as
# WhatsappNumbersTest: User and UserPermission open their own pools.
class WhatsappArchiveAndGroupsTest < ActionDispatch::IntegrationTest
  include Devise::Test::IntegrationHelpers

  self.use_transactional_tests = false

  COMPANY = 'test'
  JSON_ACCEPT = { 'Accept' => 'application/json' }.freeze
  CUSTOMER = '923001230001@s.whatsapp.net'
  GROUP = '120363000000000001@g.us'

  setup do
    Thread.current[:ar_connection_key] = :test
    FakeEvolution.start!
    EvolutionApi.forget_instances
    @admin = User.create!(name: 'Wa Admin', email: "wa-ag-#{SecureRandom.hex(3)}@example.com",
                          password: 'secret-pass-1', roles: [:super_admin], company_type: 'testing')
    @seller = User.create!(name: 'Wa Seller', email: "wa-ag-s-#{SecureRandom.hex(3)}@example.com",
                           password: 'secret-pass-1', roles: [:staff], company_type: 'testing', created_by_id: @admin.id)
    UserPermission.where(user_id: [@admin.id, @seller.id]).update_all(can_accessed: true, is_hidden: false)
    @number = WhatsappNumber.for_company(COMPANY).first
    FakeEvolution.link(@number.instance, phone: '923001112222')
    # Only this test's own entries: the test cache is tmp/cache itself.
    forget_cache
    FakeEvolution.chats[@number.instance] << CUSTOMER << GROUP
  end

  teardown do
    FakeEvolution.stop!
    if @number
      forget_cache
    end
    WhatsappNumber.where(company: COMPANY).delete_all
    conn = ActiveRecord::Base.connection
    written = (conn.tables - %w[schema_migrations ar_internal_metadata whatsapp_numbers]).select do |table|
      conn.select_value("SELECT 1 FROM #{conn.quote_table_name(table)} LIMIT 1")
    end
    conn.disable_referential_integrity do
      written.each { |table| conn.execute("DELETE FROM #{conn.quote_table_name(table)}") }
    end
  end

  def forget_cache
    WhatsappCache.store.delete("whatsapp-groups/#{@number.instance}")
    WhatsappCache.store.delete(WhatsappLabels.catalog_key(@number.instance))
    WhatsappCache.store.delete(WhatsappLabels.chats_key(@number.instance))
    WhatsappCache.store.delete("#{WhatsappChatList.key(@number.instance)}/every")
    WhatsappCache.store.delete("whatsapp-pinned-chat/#{@number.instance}/#{OLD_CUSTOMER}")
  end

  def listed
    get '/whatsapp-chats', headers: JSON_ACCEPT
    assert_response :success
    response.parsed_body['chats'].to_h { |c| [c['jid'], c['archived']] }
  end

  test 'archiving moves a chat under Archived, here and on the phone, and back' do
    sign_in @admin
    assert_equal({ CUSTOMER => false, GROUP => false }, listed)

    post '/whatsapp-chats/archive', params: { jid: CUSTOMER, archived: true }, as: :json, headers: JSON_ACCEPT

    assert_response :success
    assert_equal({ 'archived' => true, 'phone' => true }, response.parsed_body)
    assert_equal [[@number.instance, CUSTOMER, true]], FakeEvolution.archives
    assert_equal({ CUSTOMER => true, GROUP => false }, listed)

    post '/whatsapp-chats/archive', params: { jid: CUSTOMER, archived: false }, as: :json, headers: JSON_ACCEPT

    assert_equal false, response.parsed_body['archived']
    assert_equal [@number.instance, CUSTOMER, false], FakeEvolution.archives.last
    assert_equal({ CUSTOMER => false, GROUP => false }, listed)
  end

  def archive(jid, archived: true, **more)
    post '/whatsapp-chats/archive', params: { jid: jid, archived: archived, **more }, as: :json, headers: JSON_ACCEPT
    assert_response :success
  end

  def second_number
    WhatsappNumber.create!(company: COMPANY, label: 'Second', instance: WhatsappNumber.new_instance_name(COMPANY)).tap do |n|
      FakeEvolution.link(n.instance, phone: '923004445555')
      FakeEvolution.chats[n.instance] << CUSTOMER << GROUP
    end
  end

  test 'an archived chat is still archived on every later login, for everyone' do
    sign_in @admin
    archive GROUP
    archive CUSTOMER
    WhatsappCache.store.delete(WhatsappChatList.key(@number.instance))

    [@admin, create_colleague].each do |user|
      reset!
      sign_in user
      assert_equal({ CUSTOMER => true, GROUP => true }, listed)
    end
  end

  def create_colleague
    User.create!(name: 'Wa Two', email: "wa-ag-2-#{SecureRandom.hex(3)}@example.com",
                 password: 'secret-pass-1', roles: [:super_admin], company_type: 'testing').tap do |user|
      UserPermission.where(user_id: user.id).update_all(can_accessed: true, is_hidden: false)
    end
  end

  test 'a group is archived on every number, a customer only on the one' do
    other = second_number
    sign_in @admin
    archive GROUP
    archive CUSTOMER

    get '/whatsapp-chats', params: { wa_number: other.id }, headers: JSON_ACCEPT
    assert_equal({ CUSTOMER => false, GROUP => true }, response.parsed_body['chats'].to_h { |c| [c['jid'], c['archived']] })

    # And back, from either.
    archive GROUP, archived: false, wa_number: other.id
    assert_equal({ CUSTOMER => true, GROUP => false }, listed)
  end

  test 'a chat WhatsApp files under another address later stays archived' do
    lid = '180012345678901@lid'
    WhatsappArchivedChat.set!(@number, [CUSTOMER], archived: true)
    mark = ->(jids) { WhatsappArchivedChat.mark(@number, [{ jids: jids }]).first[:archived] }

    assert_not mark.([lid]), 'nothing says yet whose address it is'
    assert mark.([CUSTOMER, lid])
    assert mark.([lid]), 'learned from the chat that had both'

    WhatsappArchivedChat.set!(@number, [lid], archived: false)
    assert_not mark.([CUSTOMER, lid])
    assert_equal 0, WhatsappArchivedChat.count
  end

  test 'chats archived in files before are brought over' do
    file = Rails.root.join('storage/whatsapp/archived', "#{@number.instance}.json")
    FileUtils.mkdir_p(file.dirname)
    File.write(file, { GROUP => 1_798_000_000, CUSTOMER => 1_798_000_500 }.to_json)
    require Rails.root.join('db/migrate/20261225211539_create_whatsapp_archived_chats.rb')
    ActiveRecord::Migration.suppress_messages { CreateWhatsappArchivedChats.new.send(:bring_over_files) }

    sign_in @admin
    assert_equal({ CUSTOMER => true, GROUP => true }, listed)
    archive GROUP, archived: false
    assert_equal({ CUSTOMER => true, GROUP => false }, listed)
  ensure
    FileUtils.rm_f(file) if file
  end

  # ── pins (#pin): the dock's own, shared by everyone ────────────────────
  def pin(jid, pinned: true)
    post '/whatsapp-chats/pin', params: { jid: jid, pinned: pinned }, as: :json, headers: JSON_ACCEPT
  end

  def pins
    get '/whatsapp-chats', headers: JSON_ACCEPT
    assert_response :success
    response.parsed_body['chats'].to_h { |c| [c['jid'], c['pinned']] }
  end

  test 'a pinned chat is marked, and unpins' do
    sign_in @admin
    freeze_time do
      pin GROUP
      assert_response :success
      assert_equal Time.current.to_i, response.parsed_body['pinned']
      assert_equal({ CUSTOMER => nil, GROUP => Time.current.to_i }, pins)
    end
    assert_empty FakeEvolution.archives, 'nothing is sent to the phone'

    pin GROUP, pinned: false
    assert_response :success
    assert_nil response.parsed_body['pinned']
    assert_equal({ CUSTOMER => nil, GROUP => nil }, pins)
  end

  test 'a pin stays for everyone, in every later session' do
    sign_in @admin
    pin CUSTOMER
    other = User.create!(name: 'Wa Admin 2', email: "wa-ag-2-#{SecureRandom.hex(3)}@example.com",
                         password: 'secret-pass-1', roles: [:super_admin], company_type: 'testing')
    UserPermission.where(user_id: other.id).update_all(can_accessed: true, is_hidden: false)
    sign_out @admin
    sign_in other
    assert pins[CUSTOMER], 'pinned by a colleague'

    reset!
    sign_in @admin
    assert pins[CUSTOMER], 'and still there on the next login'

    pin CUSTOMER, pinned: false
    assert_nil pins[CUSTOMER]
    assert_equal 0, WhatsappPin.count
  end

  test 'a number has room for a limited number of pinned chats' do
    sign_in @admin
    jids = Array.new(WhatsappPin::MAX_CHATS + 1) { |i| format('9230012320%02d@s.whatsapp.net', i) }
    jids[0..-2].each { |jid| WhatsappPin.set_chat!(@number, [jid], pinned: true) }

    pin jids.last
    assert_response :unprocessable_entity
    assert_match "Up to #{WhatsappPin::MAX_CHATS}", response.parsed_body['error'].to_s
    pin jids.first
    assert_response :success, 'pinning a pinned chat again is fine'
  end

  test 'a pinned chat stays in the list however old' do
    66.times { |i| FakeEvolution.chats[@number.instance] << format('9230012310%02d@s.whatsapp.net', i) }
    FakeEvolution.chats[@number.instance] << OLD_CUSTOMER
    sign_in @admin
    assert_not_includes pins.keys, OLD_CUSTOMER, 'the latest-chats list stops before it'

    pin OLD_CUSTOMER
    assert pins[OLD_CUSTOMER]
  end

  # A busy number fills the newest page in an hour or two: the list goes on
  # a page at a time, each overlapping the one before by a few chats.
  test 'older chats come a page at a time, until there are no more' do
    130.times { |i| FakeEvolution.chats[@number.instance] << format('923001240%03d@s.whatsapp.net', i) }
    every = [CUSTOMER, GROUP] + Array.new(130) { |i| format('923001240%03d@s.whatsapp.net', i) }
    sign_in @admin

    get '/whatsapp-chats', headers: JSON_ACCEPT
    first = response.parsed_body
    assert_equal [1, true, WhatsappChatList::PER], [first['page'], first['more'], first['chats'].size]

    get '/whatsapp-chats', params: { page: 2 }, headers: JSON_ACCEPT
    second = response.parsed_body
    assert_equal [2, true], second.values_at('page', 'more')
    assert_nil second['live'], 'an older page is only chats'
    assert_equal every[55, 65].sort, second['chats'].map { |c| c['jid'] }.sort

    get '/whatsapp-chats', params: { page: 3 }, headers: JSON_ACCEPT
    third = response.parsed_body
    assert_equal [3, false], third.values_at('page', 'more')

    seen = [first, second, third].flat_map { |b| b['chats'].map { |c| c['jid'] } }
    assert_equal every.sort, seen.uniq.sort, 'every chat on some page'
  end

  test 'a short list says there is nothing older' do
    sign_in @admin
    get '/whatsapp-chats', headers: JSON_ACCEPT

    assert_equal false, response.parsed_body['more']
  end

  test 'archiving a pinned chat unpins it' do
    sign_in @admin
    pin CUSTOMER
    post '/whatsapp-chats/archive', params: { jid: CUSTOMER, archived: true }, as: :json, headers: JSON_ACCEPT

    assert_nil pins[CUSTOMER]
  end

  test 'only the whole inbox may pin' do
    sign_in @seller
    pin CUSTOMER

    assert_response :forbidden
  end

  test 'a chat stays archived in the dock when the phone cannot be told' do
    sign_in @admin
    FakeEvolution.archive_error = 'Last message not found'

    post '/whatsapp-chats/archive', params: { jid: CUSTOMER, archived: true }, as: :json, headers: JSON_ACCEPT

    assert_response :success
    assert_equal({ 'archived' => true, 'phone' => false }, response.parsed_body)
    assert listed[CUSTOMER]
  end

  test 'only the whole inbox may archive' do
    sign_in @seller

    post '/whatsapp-chats/archive', params: { jid: CUSTOMER, archived: true }, as: :json, headers: JSON_ACCEPT

    assert_response :forbidden
    assert_empty FakeEvolution.archives
  end

  test 'Groups lists every group the number is in, by subject, archived ones marked' do
    FakeEvolution.groups[@number.instance].push(
      { 'id' => GROUP, 'subject' => 'Drivers Group', 'size' => 14 },
      { 'id' => '120363000000000002@g.us', 'subject' => 'Adil Trip Medinah', 'size' => 3 }
    )
    WhatsappArchivedChat.set!(@number, [GROUP], archived: true)
    sign_in @admin

    get '/whatsapp-chats/groups', headers: JSON_ACCEPT

    assert_response :success
    groups = response.parsed_body['groups']
    assert_equal ['Adil Trip Medinah', 'Drivers Group'], groups.map { |g| g['name'] }
    assert_equal [false, true], groups.map { |g| g['archived'] }
    assert(groups.all? { |g| g['group'] })
    assert FakeEvolution.called?(:get, "/group/fetchAllGroups/#{@number.instance}?getParticipants=false")

    # Cached: WhatsApp answers it slowly.
    FakeEvolution.calls.clear
    get '/whatsapp-chats/groups', headers: JSON_ACCEPT
    assert_equal 2, response.parsed_body['groups'].size
    assert_not FakeEvolution.called?(:get, "/group/fetchAllGroups/#{@number.instance}?getParticipants=false")
  end

  test 'only the whole inbox lists groups' do
    sign_in @seller

    get '/whatsapp-chats/groups', headers: JSON_ACCEPT

    assert_response :forbidden
  end

  # ── labels ─────────────────────────────────────────────────────────────
  def with_labels
    FakeEvolution.labels[@number.instance].push(
      { 'id' => '5', 'name' => 'DRIVERS GROUP', 'color' => '13' },
      { 'id' => '6', 'name' => 'INVOICE', 'color' => '6' },
      # WhatsApp's own list filter, synced as a label on personal accounts.
      { 'id' => '1', 'name' => 'Unread', 'color' => '0' }
    )
    FakeEvolution.chat_labels[@number.instance][GROUP] = ['5']
  end

  def chat_labels
    get '/whatsapp-chats', headers: JSON_ACCEPT
    assert_response :success
    response.parsed_body['chats'].to_h { |c| [c['jid'], c['labels']] }
  end

  test 'the list carries the phone’s labels, and which chats have them' do
    with_labels
    sign_in @admin

    get '/whatsapp-chats', headers: JSON_ACCEPT

    body = response.parsed_body
    assert_equal [['DRIVERS GROUP', 13], ['INVOICE', 6]], body['labels'].map { |l| l.values_at('name', 'color') }
    assert_equal({ CUSTOMER => [], GROUP => ['5'] }, body['chats'].to_h { |c| [c['jid'], c['labels']] })

    # Remembered: the next load asks the gateway again for nothing.
    FakeEvolution.calls.clear
    chat_labels
    assert_not FakeEvolution.calls.any? { |verb, path| verb == :get && path.start_with?('/chat/findChatByRemoteJid/') }
  end

  test 'a label goes on and off a chat, on the phone too' do
    with_labels
    sign_in @admin
    chat_labels

    post '/whatsapp-chats/label', params: { jid: CUSTOMER, label_id: '6', add: true }, as: :json, headers: JSON_ACCEPT

    assert_response :success
    assert_equal ['6'], response.parsed_body['labels']
    assert_equal [@number.instance, '923001230001', '6', 'add'], FakeEvolution.label_changes.last
    assert_equal ['6'], chat_labels[CUSTOMER]

    post '/whatsapp-chats/label', params: { jid: GROUP, label_id: '5', add: false }, as: :json, headers: JSON_ACCEPT

    assert_equal [], response.parsed_body['labels']
    assert_equal [@number.instance, GROUP, '5', 'remove'], FakeEvolution.label_changes.last
    assert_equal [], chat_labels[GROUP]
  end

  test 'a label the number does not have is refused' do
    with_labels
    sign_in @admin

    post '/whatsapp-chats/label', params: { jid: CUSTOMER, label_id: '1', add: true }, as: :json, headers: JSON_ACCEPT

    assert_response :unprocessable_entity
    assert_empty FakeEvolution.label_changes
  end

  test 'only the whole inbox may label chats' do
    with_labels
    sign_in @seller

    post '/whatsapp-chats/label', params: { jid: CUSTOMER, label_id: '6', add: true }, as: :json, headers: JSON_ACCEPT

    assert_response :forbidden
    assert_empty FakeEvolution.label_changes
  end

  # A label chip (#labelled) looks through every chat, not just the latest
  # ones the list holds: Rawahel's "Update invoice" chat was 473rd.
  OLD_CUSTOMER = '923001239999@s.whatsapp.net'

  def with_old_labelled_chat
    with_labels
    66.times { |i| FakeEvolution.chats[@number.instance] << format('9230012310%02d@s.whatsapp.net', i) }
    FakeEvolution.chats[@number.instance] << OLD_CUSTOMER
    FakeEvolution.chat_labels[@number.instance][OLD_CUSTOMER] = ['6']
  end

  def labelled(name)
    get '/whatsapp-chats/labelled', params: { name: name }, headers: JSON_ACCEPT
    assert_response :success
    response.parsed_body['chats'].to_h { |c| [c['jid'], c['labels']] }
  end

  test 'a label chip finds labelled chats however old, groups too' do
    with_old_labelled_chat
    sign_in @admin

    assert_not_includes chat_labels.keys, OLD_CUSTOMER, 'the latest-chats list stops before it'
    assert_equal({ OLD_CUSTOMER => ['6'] }, labelled('INVOICE'))
    assert_equal({ GROUP => ['5'] }, labelled('DRIVERS GROUP'))
  end

  test 'a label chip reads each chat’s labels once' do
    with_old_labelled_chat
    sign_in @admin
    labelled('INVOICE')

    FakeEvolution.calls.clear
    assert_equal({ OLD_CUSTOMER => ['6'] }, labelled('INVOICE'))
    assert_not FakeEvolution.calls.any? { |verb, path| verb == :get && path.start_with?('/chat/findChatByRemoteJid/') }
    assert_not FakeEvolution.called?(:post, "/chat/findChats/#{@number.instance}"), 'every chat is kept a while too'
  end

  test 'a label the phone moved shows in the chip at once' do
    with_old_labelled_chat
    sign_in @admin
    labelled('INVOICE')

    WhatsappEventsEndpoint.process(@number.instance, {
      'event' => 'labels.association', 'instance' => @number.instance,
      'data' => { 'type' => 'remove', 'chatId' => OLD_CUSTOMER, 'labelId' => '6' }
    })

    assert_equal({}, labelled('INVOICE'))
  end

  # A number with thousands of chats: the chip answers within its budget
  # with what it has, more: true, and each next ask picks up where the last
  # stopped until every chat is read.
  test 'a label chip answers in rounds when its time runs out' do
    with_old_labelled_chat
    sign_in @admin
    rounds = []
    with_label_budget(0) do
      10.times do
        get '/whatsapp-chats/labelled', params: { name: 'INVOICE' }, headers: JSON_ACCEPT
        assert_response :success
        rounds << response.parsed_body
        break unless rounds.last['more']
      end
    end

    assert rounds.size > 1, 'the first round stops early'
    assert rounds.first['more']
    assert_not rounds.last['more'], 'every chat is read in the end'
    assert_equal [OLD_CUSTOMER], rounds.last['chats'].map { |c| c['jid'] }
    assert rounds.first['checked'] < rounds.first['total'], 'the first round says how far it got'
    assert_equal rounds.last['total'], rounds.last['checked']
    asked = FakeEvolution.calls.count { |verb, path| verb == :get && path.start_with?('/chat/findChatByRemoteJid/') }
    assert asked < 100, "no chat is asked twice (#{asked} asks)"
  end

  test 'with the labels webhook on, a chat’s labels are trusted for hours' do
    with_old_labelled_chat
    sign_in @admin
    with_env('EVOLUTION_WEBHOOK_URL' => 'https://crm.example.test') do
      labelled('INVOICE')
      FakeEvolution.calls.clear

      travel 1.hour do
        labelled('INVOICE')
        assert_not FakeEvolution.calls.any? { |verb, path| verb == :get && path.start_with?('/chat/findChatByRemoteJid/') }
      end
    end
  end

  def with_label_budget(seconds)
    saved = WhatsappChatsController::LABEL_BUDGET
    WhatsappChatsController.send(:remove_const, :LABEL_BUDGET)
    WhatsappChatsController.const_set(:LABEL_BUDGET, seconds)
    yield
  ensure
    WhatsappChatsController.send(:remove_const, :LABEL_BUDGET)
    WhatsappChatsController.const_set(:LABEL_BUDGET, saved)
  end

  def with_env(vars)
    saved = vars.keys.to_h { |k| [k, ENV[k]] }
    vars.each { |k, v| ENV[k] = v }
    yield
  ensure
    saved.each { |k, v| ENV[k] = v }
  end

  test 'a label chip for a label the number does not have finds nothing' do
    with_old_labelled_chat
    sign_in @admin

    assert_equal({}, labelled('No such label'))
    assert_equal({}, labelled(''))
  end

  test 'only the whole inbox filters by label' do
    with_old_labelled_chat
    sign_in @seller

    get '/whatsapp-chats/labelled', params: { name: 'INVOICE' }, headers: JSON_ACCEPT

    assert_response :forbidden
  end

  test 'a label put on a chat on the phone shows through the webhook, and tells the dock' do
    with_labels
    sign_in @admin
    chat_labels

    events = WhatsappEventsEndpoint.process(@number.instance, {
      'event' => 'labels.association', 'instance' => @number.instance,
      'data' => { 'type' => 'add', 'chatId' => CUSTOMER, 'labelId' => '5' }
    })

    assert_equal [{ type: 'labels', instance: @number.instance }], events
    assert_equal ['5'], chat_labels[CUSTOMER]
  end
end
