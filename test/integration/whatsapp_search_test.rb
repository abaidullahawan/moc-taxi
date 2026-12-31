# frozen_string_literal: true

require 'test_helper'
require 'minitest/mock'

# The chat dock's search box, as WhatsApp's: messages by their text
# (#search_messages) and contacts with no chat (#search's contacts:), and
# opening a thread back to a found message (#messages?through=). Chats by name
# are in WhatsappEditDeleteSearchTest. The gateway is FakeEvolution.
class WhatsappSearchTest < ActionDispatch::IntegrationTest
  include Devise::Test::IntegrationHelpers

  self.use_transactional_tests = false

  COMPANY = 'test'
  JSON_ONLY = { 'Accept' => 'application/json' }.freeze

  setup do
    Thread.current[:ar_connection_key] = :test
    FakeEvolution.start!
    EvolutionApi.forget_instances
    @admin = make_user([:super_admin])
    @number = WhatsappNumber.for_company(COMPANY).first
    FakeEvolution.link(@number.instance, phone: '923001112222')
    forget_chats
    WhatsappPhonebook.forget(@number.instance)
    @phone = "92300#{rand(1_000_000..9_999_999)}"
    @jid = "#{@phone}@s.whatsapp.net"
    FakeEvolution.chats[@number.instance] << @jid
    sign_in @admin
  end

  teardown do
    FakeEvolution.stop!
    WhatsappPhonebook.forget(@number.instance)
    [WhatsappMessage, WhatsappGroupMessage, WhatsappContact, WhatsappNumber].each { |model| model.where(company: COMPANY).delete_all }
    conn = ActiveRecord::Base.connection
    written = (conn.tables - %w[schema_migrations ar_internal_metadata whatsapp_numbers]).select do |table|
      conn.select_value("SELECT 1 FROM #{conn.quote_table_name(table)} LIMIT 1")
    end
    conn.disable_referential_integrity do
      written.each { |table| conn.execute("DELETE FROM #{conn.quote_table_name(table)}") }
    end
  end

  def make_user(roles)
    user = User.create!(name: 'Wa User', email: "wa-search-#{SecureRandom.hex(3)}@example.com",
                        password: 'secret-pass-1', roles: roles, company_type: 'testing')
    UserPermission.where(user_id: user.id).update_all(can_accessed: true, is_hidden: false)
    user
  end

  def forget_chats
    WhatsappCache.store.delete("#{WhatsappChatList.key(@number.instance)}/every")
  end

  def keep(text, at: 1.hour.ago, jid: @jid, from_me: false, message: nil, number: @number)
    id = "MSG#{SecureRandom.hex(6).upcase}"
    WhatsappMessage.store(number, { 'key' => { 'id' => id, 'remoteJid' => jid, 'fromMe' => from_me },
                                    'messageTimestamp' => at.to_i, 'message' => message || { 'conversation' => text } })
    id
  end

  def found(term, **params)
    get '/whatsapp-chats/search/messages', params: { q: term, **params }, headers: JSON_ONLY
    assert_response :success
    response.parsed_body
  end

  def ids(term, **params) = found(term, **params)['messages'].pluck('id')

  def contacts(term)
    get '/whatsapp-chats/search', params: { q: term }, headers: JSON_ONLY
    assert_response :success
    response.parsed_body['contacts']
  end

  # ── messages ───────────────────────────────────────────────────────────
  test 'messages are found by their words in any order, newest first, with their chat' do
    old = keep('Plot price is 50 lakh', at: 3.days.ago)
    new = keep('what PRICE for the corner plot?', at: 1.day.ago, from_me: true)
    keep('see you tomorrow')

    body = found('plot price')
    assert_equal [new, old], body['messages'].pluck('id')
    assert_equal [@jid], body['messages'].pluck('chat').uniq
    assert_equal [@phone], body['chats'].pluck('phone')
    assert_not body['more']
  end

  test 'a % or _ is looked for as written' do
    keep('ten percent off')
    hit = keep('10% off')
    assert_equal [hit], ids('0%')
  end

  test 'a photo with no caption is not a message saying photo' do
    keep(nil, message: { 'imageMessage' => {} })
    captioned = keep(nil, message: { 'imageMessage' => { 'caption' => 'photo of the plot' } })
    assert_equal [captioned], ids('photo')
  end

  test 'a message deleted from the dock is not found' do
    id = keep('wrong price sent', from_me: true)
    assert_equal [id], ids('wrong price')
    post '/whatsapp-chats/unsend', params: { jid: @jid, id: id }.to_json,
                                   headers: JSON_ONLY.merge('Content-Type' => 'application/json')
    assert_response :success
    assert_empty ids('wrong price')
  end

  test 'chats of a phone unlinked since are not found' do
    keep('old phone secret', jid: '923219998888@s.whatsapp.net', at: 2.days.ago)
    assert_empty ids('secret')
  end

  test 'more messages come a page at a time' do
    all = (1..35).map { |i| keep("invoice #{i}", at: i.minutes.ago) }
    first = found('invoice')
    assert first['more']
    assert_equal all.first(30), first['messages'].pluck('id')
    second = found('invoice', page: 2)
    assert_equal all.last(5), second['messages'].pluck('id')
    assert_not second['more']
  end

  test "another company's messages are not found" do
    other = WhatsappNumber.create!(company: 'other_co', label: 'Other', instance: "other-#{SecureRandom.hex(3)}")
    keep('shared word', number: other)
    assert_empty ids('shared word')
  ensure
    WhatsappMessage.where(company: 'other_co').delete_all
    WhatsappNumber.where(company: 'other_co').delete_all
  end

  test 'someone without an inbox cannot search messages' do
    keep('private price')
    sign_in make_user([:staff])
    get '/whatsapp-chats/search/messages', params: { q: 'price' }, headers: JSON_ONLY
    assert_response :forbidden
  end

  # ── groups ─────────────────────────────────────────────────────────────
  GROUP = '120363020000000001@g.us'

  def keep_group(text, at: 1.hour.ago, from_me: false, message: nil, id: "GRP#{SecureRandom.hex(6).upcase}")
    FakeEvolution.chats[@number.instance] << GROUP unless FakeEvolution.chats[@number.instance].include?(GROUP)
    WhatsappMessage.store(@number, { 'key' => { 'id' => id, 'remoteJid' => GROUP, 'fromMe' => from_me,
                                                'participant' => ('923335557777@s.whatsapp.net' unless from_me) }.compact,
                                     'pushName' => ('Bilal' unless from_me), 'messageTimestamp' => at.to_i,
                                     'message' => message || { 'conversation' => text } })
    id
  end

  test 'what was written in a group is found, with who wrote it, among the other messages' do
    old = keep('cement rate 1200', at: 3.days.ago)
    group = keep_group('Cement rate is up again', at: 2.days.ago)
    new = keep('ok, cement rate noted', at: 1.day.ago)

    body = found('cement rate')
    assert_equal [new, group, old], body['messages'].pluck('id')
    hit = body['messages'].second
    assert_equal [GROUP, 'Bilal'], hit.values_at('chat', 'author')
    assert(body['chats'].find { |c| c['jid'] == GROUP }['group'])
    assert_not WhatsappMessage.exists?(message_id: group), 'one-to-one chats only there'
  end

  test 'a group photo with no words is not kept; a caption is, until it is deleted for everyone' do
    keep_group(nil, message: { 'imageMessage' => {} })
    assert_equal 0, WhatsappGroupMessage.count
    id = keep_group(nil, message: { 'imageMessage' => { 'caption' => 'site photo' } })
    assert_equal [id], ids('site photo')
    WhatsappInbox.stub(:message, { id: id, ts: Time.now.to_i, deleted: true }) { keep_group(nil, id: id) }
    assert_empty ids('site photo')
  end

  test 'pages run through one-to-one and group messages together' do
    all = (1..35).map { |i| i.even? ? keep("receipt #{i}", at: i.minutes.ago) : keep_group("receipt #{i}", at: i.minutes.ago) }
    first = found('receipt')
    assert first['more']
    assert_equal all.first(30), first['messages'].pluck('id')
    second = found('receipt', page: 2)
    assert_equal all.last(5), second['messages'].pluck('id')
    assert_not second['more']
  end

  test 'the first search on a number has its older history copied, once' do
    SharedCache.delete(WhatsappHistoryBackfillJob.key(:searched, @number))
    FakeEvolution.chats[@number.instance] << GROUP
    FakeEvolution.add_message(@number.instance, GROUP, text: 'gate pass from before', at: 40.days.ago, id: 'GRPOLD0001')
    assert_enqueued_jobs(1, only: WhatsappHistoryBackfillJob) { 2.times { assert_empty ids('gate pass') } }
    perform_enqueued_jobs(only: WhatsappHistoryBackfillJob)
    assert_equal ['GRPOLD0001'], ids('gate pass')
  ensure
    SharedCache.delete(WhatsappHistoryBackfillJob.key(:searched, @number))
  end

  test 'a search does not wait for the gateway to list every chat again' do
    keep('plot price')
    ids('plot')
    calls = -> { FakeEvolution.calls.count { |_, path| path.include?('findChats') } }
    before = calls.call
    travel 30.minutes do
      assert_enqueued_with(job: WhatsappChatListJob, args: [@number.instance]) { assert_equal 1, ids('plot').size }
      assert_equal before, calls.call
    end
  end

  # ── contacts ───────────────────────────────────────────────────────────
  test 'saved contacts and leads with no chat are listed, those with one are not' do
    WhatsappContact.save_for!(COMPANY, '923331234567', 'Ali Raza Khan')
    WhatsappContact.save_for!(COMPANY, @phone, 'Ali Khan Chatted')
    lead = Lead.create!(name: 'Khan Alia Buyer')
    Contact.create!(contactable: lead, mobile: '0345-7654321')

    assert_equal([['Ali Raza Khan', '923331234567'], ['Khan Alia Buyer', '923457654321']],
                 contacts('khan ali').map { |c| c.values_at('name', 'phone') })
    assert_equal ['Ali Raza Khan'], contacts('0333 1234').pluck('name')
  end

  test "someone on one number is not shown other people's leads" do
    lead = Lead.create!(name: 'Hidden Buyer')
    Contact.create!(contactable: lead, mobile: '03457654321')
    staff = make_user([:staff])
    @number.update!(user_ids: [staff.id])
    sign_in staff
    assert_empty contacts('hidden')
    lead.update_columns(assigned_to_id: staff.id)
    assert_equal ['Hidden Buyer'], contacts('hidden').pluck('name')
  end

  # ── opening a found message ────────────────────────────────────────────
  test 'a thread is read back to an old message in one reply, and goes on from there' do
    (1..150).each do |i|
      FakeEvolution.add_message(@number.instance, @jid, text: "line #{i}", at: i.minutes.ago, id: "LINE#{format('%04d', i)}")
    end
    get '/whatsapp-chats/messages', params: { jid: @jid, through: 100.minutes.ago.to_i }, headers: JSON_ONLY
    assert_response :success
    body = response.parsed_body
    assert_includes body['messages'].pluck('id'), 'LINE0100'
    assert_equal 0, body['messages'].size % 40 if body['more']

    get '/whatsapp-chats/messages', params: { jid: @jid }, headers: JSON_ONLY
    assert_equal 40, response.parsed_body['messages'].size
    assert response.parsed_body['more']
  end
end
