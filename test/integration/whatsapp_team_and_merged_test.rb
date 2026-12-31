# frozen_string_literal: true

require 'test_helper'
require 'minitest/mock'

# Three things the whole inbox gained on 2026-12-10:
#
#   * who on the team sent each message: the dock's thread names the sender
#     (sent_by), and Settings → WhatsApp's "Team activity" counts them
#     (WhatsappActivity);
#   * automatic leads per number (WhatsappNumber#auto_leads), ticked under
#     "New numbers as leads";
#   * "All numbers": every linked number's chats in one list
#     (WhatsappChatsController#merged_index), with one live ticket for all.
#
# The gateway is FakeEvolution, never a real one. Not transactional, for the
# same reason as WhatsappNumbersTest: User and UserPermission open their own pools.
class WhatsappTeamAndMergedTest < ActionDispatch::IntegrationTest
  include Devise::Test::IntegrationHelpers
  include ActiveJob::TestHelper

  self.use_transactional_tests = false

  COMPANY = 'test'
  HTML = { 'Accept' => 'text/html' }.freeze
  JSON_ACCEPT = { 'Accept' => 'application/json' }.freeze

  setup do
    Thread.current[:ar_connection_key] = :test
    FakeEvolution.start!
    EvolutionApi.forget_instances
    @admin = User.create!(name: 'Wa Admin', email: "wa-tm-#{SecureRandom.hex(3)}@example.com",
                          password: 'secret-pass-1', roles: [:super_admin], company_type: 'testing')
    @seller = User.create!(name: 'Wa Seller', email: "wa-tm-s-#{SecureRandom.hex(3)}@example.com",
                           password: 'secret-pass-1', roles: [:staff], company_type: 'testing', created_by_id: @admin.id)
    UserPermission.where(user_id: [@admin.id, @seller.id]).update_all(can_accessed: true, is_hidden: false)
    @primary = WhatsappNumber.for_company(COMPANY).first
    @phone = "92300#{rand(1_000_000..9_999_999)}"
  end

  teardown do
    FakeEvolution.stop!
    Sidekiq.redis { |r| r.del("moc:whatsapp:auto_lead:#{COMPANY}:#{@phone}") }
    WhatsappMessage.where(company: COMPANY).delete_all
    WhatsappSetting.where(company: COMPANY).delete_all
    WhatsappNumber.where(company: COMPANY).delete_all
    conn = ActiveRecord::Base.connection
    written = (conn.tables - %w[schema_migrations ar_internal_metadata whatsapp_numbers]).select do |table|
      conn.select_value("SELECT 1 FROM #{conn.quote_table_name(table)} LIMIT 1")
    end
    conn.disable_referential_integrity do
      written.each { |table| conn.execute("DELETE FROM #{conn.quote_table_name(table)}") }
    end
  end

  def add_number(label)
    WhatsappNumber.create!(company: COMPANY, label: label, instance: WhatsappNumber.new_instance_name(COMPANY))
  end

  def incoming(number, text: 'Hi, is the plot available?')
    post '/whatsapp-events', params: {
      event: 'messages.upsert', instance: number.instance,
      data: { 'key' => { 'id' => SecureRandom.hex(8), 'remoteJid' => "#{@phone}@s.whatsapp.net", 'fromMe' => false },
              'pushName' => 'Bilal', 'messageType' => 'conversation', 'message' => { 'conversation' => text },
              'messageTimestamp' => Time.current.to_i }
    }.to_json, headers: { 'Content-Type' => 'application/json', WhatsappLive::HEADER => WhatsappLive.token(number.instance) }
    assert_response :no_content
  end

  # ── who sent it ─────────────────────────────────────────────────────────

  test 'a message sent from the dock names its sender in the thread; one from the phone does not' do
    FakeEvolution.link(@primary.instance, phone: '923001112222')
    jid = "#{@phone}@s.whatsapp.net"
    FakeEvolution.add_message(@primary.instance, jid, text: 'Typed on the phone', at: 1.minute.ago, from_me: true)
    sign_in @admin

    post '/whatsapp-chats/messages', params: { jid: jid, text: 'Sent from the app' }.to_json,
                                     headers: JSON_ACCEPT.merge('Content-Type' => 'application/json')
    assert_response :success
    assert_equal 'Wa Admin', response.parsed_body['sent_by']

    get '/whatsapp-chats/messages', params: { jid: jid }, headers: JSON_ACCEPT
    assert_response :success
    by_text = response.parsed_body['messages'].to_h { |m| [m['text'], m['sent_by']] }
    assert_equal({ 'Typed on the phone' => nil, 'Sent from the app' => 'Wa Admin' }, by_text)
  end

  test 'team activity counts each sender, and the phone apart' do
    sales = add_number('Sales')
    jid = "#{@phone}@s.whatsapp.net"
    [[@admin.id, @primary, 0.hours], [@admin.id, sales, 3.days], [@seller.id, @primary, 10.days], [nil, @primary, 1.hour],
     [@seller.id, @primary, 40.days]].each do |user_id, number, ago|
      WhatsappMessage.create!(company: COMPANY, whatsapp_number_id: number.id, instance: number.instance,
                              message_id: SecureRandom.hex(8), remote_jid: jid, from_me: true, body: 'x',
                              sent_by_user_id: user_id, sent_at: ago.ago)
    end
    # Incoming messages are not anyone's work.
    WhatsappMessage.create!(company: COMPANY, instance: @primary.instance, message_id: SecureRandom.hex(8),
                            remote_jid: jid, from_me: false, body: 'hi', sent_at: Time.current)

    rows = WhatsappActivity.for(COMPANY, numbers: [@primary, sales]).index_by(&:user_id)

    assert_equal [@admin.id, @seller.id, nil], rows.keys
    admin = rows[@admin.id]
    assert_equal [2, 2, 1], [admin.month, admin.week, admin.today]
    assert_equal ['Main number', 'Sales'], admin.numbers.sort
    assert_equal 2, admin.chats, 'one chat on each number'
    assert_equal [1, 0], [rows[@seller.id].month, rows[@seller.id].week], 'the 40-day-old message is out of range'
    assert_equal 1, rows[nil].month

    sign_in @admin
    get '/settings/whatsapp', headers: HTML
    assert_response :success
    assert_select '#wa-activity tbody tr', 3
    assert_select '#wa-activity tbody th', /Wa Admin/
    assert_select '#wa-activity tbody th', /Phone or automatic/
  end

  # ── automatic leads per number ──────────────────────────────────────────

  test 'only ticked numbers make leads automatically' do
    sales = add_number('Sales')
    WhatsappSetting.for(COMPANY).update!(lead_mode: 'auto')
    sales.update!(auto_leads: false)

    incoming(sales)
    assert_enqueued_jobs 0, only: WhatsappLeadJob

    incoming(@primary)
    assert_enqueued_with(job: WhatsappLeadJob, args: [COMPANY, @phone, 'Bilal', @primary.id])
  end

  test 'a queued lead is dropped when its number is unticked before the job runs' do
    WhatsappSetting.for(COMPANY).update!(lead_mode: 'auto')
    @primary.update!(auto_leads: false)

    WhatsappLeadMaker.stub(:call, ->(*) { flunk 'no lead should be made' }) do
      WhatsappLeadJob.perform_now(COMPANY, @phone, 'Bilal', @primary.id)
    end
  end

  test 'settings saves which numbers make leads, and lists them only under Automatically' do
    sales = add_number('Sales')
    sign_in @admin

    get '/settings/whatsapp', headers: HTML
    assert_select '[data-wa-auto-numbers][hidden]', 1, 'lead mode is off by default'
    assert_select "[data-wa-auto-numbers] input[name='auto_lead_numbers[]'][value='#{sales.id}'][checked]"

    patch '/settings/whatsapp', params: { whatsapp_setting: { lead_mode: 'auto', lead_source_id: '' },
                                          auto_lead_numbers: ['', sales.id.to_s] }, headers: HTML
    assert_redirected_to '/settings/whatsapp#wa-leads'
    assert WhatsappSetting.for(COMPANY).auto_leads?
    assert_equal [false, true], [@primary.reload.auto_leads?, sales.reload.auto_leads?]

    get '/settings/whatsapp', headers: HTML
    assert_select '[data-wa-auto-numbers]:not([hidden])', 1
    assert_select "#wa-number-#{sales.id} .crm-badge", /Auto leads/
    assert_select "#wa-number-#{@primary.id} .crm-badge", { text: /Auto leads/, count: 0 }
  end

  test 'Automatically with no number ticked is refused' do
    sign_in @admin

    patch '/settings/whatsapp', params: { whatsapp_setting: { lead_mode: 'auto', lead_source_id: '' },
                                          auto_lead_numbers: [''] }, headers: HTML

    assert_redirected_to '/settings/whatsapp#wa-leads'
    assert_match(/Tick at least one number/, flash[:alert])
    refute WhatsappSetting.for(COMPANY).auto_leads?
    assert @primary.reload.auto_leads?
  end

  test 'another company’s number id is ignored' do
    other = WhatsappNumber.create!(company: 'some_other_company', label: 'Theirs', instance: "other-#{SecureRandom.hex(3)}",
                                   auto_leads: false)
    sign_in @admin

    patch '/settings/whatsapp', params: { whatsapp_setting: { lead_mode: 'auto', lead_source_id: '' },
                                          auto_lead_numbers: [other.id.to_s] }, headers: HTML

    assert_match(/Tick at least one number/, flash[:alert])
    refute other.reload.auto_leads?
  ensure
    other&.delete
  end

  # ── All numbers ─────────────────────────────────────────────────────────

  test 'All numbers lists every linked number’s chats, each naming its number' do
    sales = add_number('Sales')
    off = add_number('Old phone')
    FakeEvolution.link(@primary.instance, phone: '923001112222')
    FakeEvolution.link(sales.instance, phone: '923003334444')
    FakeEvolution.instances[off.instance] = FakeEvolution::Instance.new('close', nil, nil)
    FakeEvolution.chats[@primary.instance] << '923001230001@s.whatsapp.net'
    FakeEvolution.chats[sales.instance] << '923001230002@s.whatsapp.net'
    # The same customer on both numbers is two conversations.
    FakeEvolution.chats[sales.instance] << '923001230001@s.whatsapp.net'
    sign_in @admin

    get '/whatsapp-chats', params: { wa_number: 'all' }, headers: JSON_ACCEPT

    assert_response :success
    body = response.parsed_body
    assert_equal ['open', true], body.values_at('state', 'all')
    pairs = body['chats'].map { |c| [c['phone'], c['number_id'], c['number_label']] }.sort
    assert_equal [['923001230001', @primary.id, 'Main number'], ['923001230001', sales.id, 'Sales'],
                  ['923001230002', sales.id, 'Sales']], pairs
    assert body['chats'].all? { |c| c['instance'].present? }
    refute FakeEvolution.called?(:post, "/chat/findChats/#{off.instance}"), 'an unlinked number is not asked'
    assert_equal [@primary.id, sales.id, off.id], body['numbers'].map { |n| n['id'] }
  end

  test 'All numbers loads older chats from every number at once' do
    sales = add_number('Sales')
    FakeEvolution.link(@primary.instance, phone: '923001112222')
    FakeEvolution.link(sales.instance, phone: '923003334444')
    70.times { |i| FakeEvolution.chats[@primary.instance] << format('923001250%03d@s.whatsapp.net', i) }
    3.times { |i| FakeEvolution.chats[sales.instance] << format('923001260%03d@s.whatsapp.net', i) }
    sign_in @admin

    get '/whatsapp-chats', params: { wa_number: 'all' }, headers: JSON_ACCEPT
    first = response.parsed_body
    assert_equal [true, 63], [first['more'], first['chats'].size], "the main number's page is full"

    get '/whatsapp-chats', params: { wa_number: 'all', page: 2 }, headers: JSON_ACCEPT
    second = response.parsed_body
    assert_equal [true, 2, false], second.values_at('all', 'page', 'more')
    assert_equal Array.new(15) { |i| format('923001250%03d', 55 + i) }, second['chats'].map { |c| c['phone'] }.sort
    assert second['chats'].all? { |c| c['number_id'] == @primary.id }
  end

  test 'an open dock is never kept waiting: the kept list at once, the gateway asked behind it' do
    sales = add_number('Sales')
    linked = [@primary, sales].each do |n|
      FakeEvolution.link(n.instance, phone: '923001112222')
      FakeEvolution.chats[n.instance] << '923001230001@s.whatsapp.net'
      WhatsappCache.forget(n.instance)
    end
    sign_in @admin
    with_webhook do
      [{ wa_number: 'all' }, { wa_number: @primary.id }].each { |which| get '/whatsapp-chats', params: which, headers: JSON_ACCEPT }
      linked.each { |n| FakeEvolution.chats[n.instance] << '923001230002@s.whatsapp.net' }
      asked = find_chats_calls

      travel 2.minutes do
        assert_enqueued_jobs 2, only: WhatsappLatestChatsJob do
          [{ wa_number: 'all' }, { wa_number: @primary.id }, { wa_number: 'all' }].each do |which|
            get '/whatsapp-chats', params: { check: 1, **which }, headers: JSON_ACCEPT
            assert_equal ['923001230001'], response.parsed_body['chats'].pluck('phone').uniq
            assert response.parsed_body['lists'].values.all? { |list| list['at'].positive? && list['wanted'].nil? }
          end
        end
        assert_equal asked, find_chats_calls

        linked.each { |n| WhatsappLatestChatsJob.perform_now(n.instance) }
        get '/whatsapp-chats', params: { check: 1, wa_number: 'all' }, headers: JSON_ACCEPT
        assert_equal 4, response.parsed_body['chats'].size
        assert_equal linked.map(&:instance).sort, response.parsed_body['lists'].keys.sort

        # Opened after a message came in: told a newer list is on its way.
        travel 5.seconds
        WhatsappChatList.changed(@primary.instance, { 'event' => 'messages.upsert' })
        get '/whatsapp-chats', params: { wa_number: 'all' }, headers: JSON_ACCEPT
        lists = response.parsed_body['lists']
        assert_operator lists[@primary.instance]['wanted'], :>, lists[@primary.instance]['at']
        assert_nil lists[sales.instance]['wanted']
      end
    end
  ensure
    linked&.each { |n| WhatsappCache.forget(n.instance) }
  end

  def with_webhook
    saved = ENV['EVOLUTION_WEBHOOK_URL']
    ENV['EVOLUTION_WEBHOOK_URL'] = 'https://crm.example.test/whatsapp-events'
    WhatsappLive.stub(:ensure_webhook, nil) { yield }
  ensure
    saved ? ENV['EVOLUTION_WEBHOOK_URL'] = saved : ENV.delete('EVOLUTION_WEBHOOK_URL')
  end

  def find_chats_calls
    FakeEvolution.calls.count { |verb, path| verb == :post && path.start_with?('/chat/findChats/') }
  end

  # Evolution's answer for a phone jid matches key.remoteJid or remoteJidAlt;
  # the fake files records by the address asked for, so they are put there.
  def lid_record(jid, lid, text, at, from_me:, alt: nil)
    { 'key' => { 'id' => SecureRandom.hex(8), 'remoteJid' => lid, 'remoteJidAlt' => alt, 'fromMe' => from_me }.compact,
      'messageType' => 'conversation', 'message' => { 'conversation' => text }, 'messageTimestamp' => at.to_i }
  end

  test "the company's phone replies filed under the contact's LID show in the thread too" do
    FakeEvolution.link(@primary.instance, phone: '923001112222')
    jid = "#{@phone}@s.whatsapp.net"
    lid = "1800#{rand(10**10..10**11 - 1)}@lid"
    # Theirs: filed under the LID with the phone beside it, so a phone search finds them.
    FakeEvolution.messages[[@primary.instance, jid]] << lid_record(jid, lid, 'Is the plot available?', 10.minutes.ago,
                                                                    from_me: false, alt: jid)
    # Ours, typed on the phone: the LID alone.
    FakeEvolution.messages[[@primary.instance, lid]] << lid_record(jid, lid, 'Yes, come on Saturday', 5.minutes.ago,
                                                                    from_me: true)
    sign_in @admin

    get '/whatsapp-chats/messages', params: { jid: jid }, headers: JSON_ACCEPT
    assert_response :success
    assert_equal ['Is the plot available?', 'Yes, come on Saturday'], response.parsed_body['messages'].map { |m| m['text'] }
    assert_includes response.parsed_body['jids'], lid
  end

  test 'a LID saved from earlier is read even when the page names none' do
    FakeEvolution.link(@primary.instance, phone: '923001112222')
    jid = "#{@phone}@s.whatsapp.net"
    lid = "1800#{rand(10**10..10**11 - 1)}@lid"
    WhatsappMessage.create!(company: COMPANY, whatsapp_number_id: @primary.id, instance: @primary.instance,
                            message_id: SecureRandom.hex(8), remote_jid: lid, phone: @phone, from_me: false,
                            body: 'old', sent_at: 1.day.ago)
    FakeEvolution.add_message(@primary.instance, jid, text: 'Hello', at: 10.minutes.ago)
    FakeEvolution.messages[[@primary.instance, lid]] << lid_record(jid, lid, 'Reply from the phone', 5.minutes.ago,
                                                                    from_me: true)
    sign_in @admin

    get '/whatsapp-chats/messages', params: { jid: jid }, headers: JSON_ACCEPT
    assert_equal ['Hello', 'Reply from the phone'], response.parsed_body['messages'].map { |m| m['text'] }
  end

  test 'a long thread loads its earlier messages a page at a time' do
    FakeEvolution.link(@primary.instance, phone: '923001112222')
    jid = "#{@phone}@s.whatsapp.net"
    95.times { |i| FakeEvolution.add_message(@primary.instance, jid, text: "Message #{i}", at: (95 - i).minutes.ago) }
    sign_in @admin

    texts = lambda do |page|
      get '/whatsapp-chats/messages', params: { jid: jid, page: page }.compact, headers: JSON_ACCEPT
      assert_response :success
      [response.parsed_body['messages'].map { |m| m['text'] }, response.parsed_body['more']]
    end

    newest, more = texts.call(nil)
    assert_equal (55..94).map { |i| "Message #{i}" }, newest, 'the newest 40, oldest first'
    assert more
    older, more = texts.call(2)
    assert_equal (15..54).map { |i| "Message #{i}" }, older
    assert more
    oldest, more = texts.call(3)
    assert_equal (0..14).map { |i| "Message #{i}" }, oldest
    assert_not more, 'nothing before the first message'
  end

  test 'a thread opened from All numbers is read from its own number' do
    sales = add_number('Sales')
    FakeEvolution.link(@primary.instance, phone: '923001112222')
    FakeEvolution.link(sales.instance, phone: '923003334444')
    jid = "#{@phone}@s.whatsapp.net"
    FakeEvolution.add_message(sales.instance, jid, text: 'Wrote to sales', at: 1.minute.ago)
    sign_in @admin

    get '/whatsapp-chats/messages', params: { jid: jid, wa_number: sales.id }, headers: JSON_ACCEPT

    assert_equal ['Wrote to sales'], response.parsed_body['messages'].map { |m| m['text'] }
  end

  test 'All numbers is the usual list for a company with one number, and not for lead-only users' do
    FakeEvolution.link(@primary.instance, phone: '923001112222')
    sign_in @admin
    get '/whatsapp-chats', params: { wa_number: 'all' }, headers: JSON_ACCEPT
    assert_response :success
    assert_nil response.parsed_body['all']
    assert_equal @primary.id, response.parsed_body.dig('number', 'id')

    add_number('Sales')
    sign_in @seller
    get '/whatsapp-chats', params: { wa_number: 'all' }, headers: JSON_ACCEPT
    assert_response :forbidden, 'without the whole inbox a lead’s number is still required'
  end

  # ── who sees which number ───────────────────────────────────────────────

  test "a user assigned to a number gets all of that number's chats and no other number's" do
    sales = add_number('Sales')
    sales.update!(user_ids: [@seller.id])
    FakeEvolution.link(@primary.instance, phone: '923001112222')
    FakeEvolution.link(sales.instance, phone: '923003334444')
    FakeEvolution.chats[@primary.instance] << '923001230001@s.whatsapp.net'
    FakeEvolution.chats[sales.instance] << '923001230002@s.whatsapp.net'
    FakeEvolution.add_message(@primary.instance, '923001230001@s.whatsapp.net', text: 'To main', at: 1.minute.ago)
    FakeEvolution.add_message(sales.instance, '923001230002@s.whatsapp.net', text: 'To sales', at: 1.minute.ago)
    sign_in @seller

    get '/inbox/whatsapp', headers: HTML
    assert_response :success, 'the Inbox page opens for an assigned user'

    get '/whatsapp-chats', headers: JSON_ACCEPT
    assert_response :success
    body = response.parsed_body
    assert_equal sales.id, body.dig('number', 'id')
    assert_equal ['923001230002'], body['chats'].map { |c| c['phone'] }, 'every chat on their number, no lead needed'
    assert_nil body['numbers'], 'no switcher'

    # Naming another number, or All numbers, still reads their own.
    get '/whatsapp-chats', params: { wa_number: @primary.id }, headers: JSON_ACCEPT
    assert_equal sales.id, response.parsed_body.dig('number', 'id')
    get '/whatsapp-chats', params: { wa_number: 'all' }, headers: JSON_ACCEPT
    assert_nil response.parsed_body['all']
    assert_equal sales.id, response.parsed_body.dig('number', 'id')

    get '/whatsapp-chats/messages', params: { jid: '923001230002@s.whatsapp.net' }, headers: JSON_ACCEPT
    assert_equal ['To sales'], response.parsed_body['messages'].map { |m| m['text'] }
    get '/whatsapp-chats/messages', params: { jid: '923001230001@s.whatsapp.net', wa_number: @primary.id },
                                    headers: JSON_ACCEPT
    assert_empty response.parsed_body['messages'], "the main number's chat is not read for them"
  end

  test 'a super admin still gets every number; a user on no number gets no inbox' do
    sales = add_number('Sales')
    FakeEvolution.link(@primary.instance, phone: '923001112222')
    FakeEvolution.link(sales.instance, phone: '923003334444')

    sign_in @admin
    get '/whatsapp-chats', params: { wa_number: sales.id }, headers: JSON_ACCEPT
    assert_equal sales.id, response.parsed_body.dig('number', 'id')
    assert_equal [@primary.id, sales.id], response.parsed_body['numbers'].map { |n| n['id'] }
    get '/whatsapp-chats', params: { wa_number: 'all' }, headers: JSON_ACCEPT
    assert response.parsed_body['all']

    sign_in @seller
    get '/inbox/whatsapp', headers: HTML
    assert_redirected_to root_path
    get '/whatsapp-chats', headers: JSON_ACCEPT
    assert_response :forbidden, 'a lead’s number is still required'
    assert_nil WhatsappChatsController.own_number(@seller)
    refute WhatsappChatsController.inbox?(@seller)
  end

  test '"Everyone sees every chat" gives a user on no number every number, and turning it off takes it back' do
    sales = add_number('Sales')
    FakeEvolution.link(@primary.instance, phone: '923001112222')
    FakeEvolution.link(sales.instance, phone: '923003334444')
    FakeEvolution.chats[@primary.instance] << '923001230001@s.whatsapp.net'
    FakeEvolution.chats[sales.instance] << '923001230002@s.whatsapp.net'
    FakeEvolution.add_message(sales.instance, '923001230002@s.whatsapp.net', text: 'To sales', at: 1.minute.ago)

    sign_in @admin
    get '/settings/whatsapp', headers: HTML
    assert_select '#wa-access .crm-badge', 'Assigned only'
    patch '/settings/whatsapp', params: { whatsapp_setting: { share_all_chats: '1' } }, headers: HTML
    assert_redirected_to '/settings/whatsapp#wa-access'
    assert WhatsappSetting.for(COMPANY).share_all_chats?
    assert_nil WhatsappSetting.for(COMPANY).welcome_message, 'the other cards are left alone'
    get '/settings/whatsapp', headers: HTML
    assert_select '#wa-access .crm-badge', 'Everyone'

    sign_in @seller
    get '/inbox/whatsapp', headers: HTML
    assert_response :success, 'the Inbox page opens without an assigned number'
    assert_select 'a[href="/inbox/whatsapp"]', { minimum: 1 }, 'and the sidebar links to it'
    get '/whatsapp-chats', params: { wa_number: sales.id }, headers: JSON_ACCEPT
    assert_equal sales.id, response.parsed_body.dig('number', 'id')
    assert_equal [@primary.id, sales.id], response.parsed_body['numbers'].map { |n| n['id'] }, 'the switcher'
    get '/whatsapp-chats', params: { wa_number: 'all' }, headers: JSON_ACCEPT
    assert_equal %w[923001230001 923001230002], response.parsed_body['chats'].map { |c| c['phone'] }.sort
    get '/whatsapp-chats/messages', params: { jid: '923001230002@s.whatsapp.net', wa_number: sales.id }, headers: JSON_ACCEPT
    assert_equal ['To sales'], response.parsed_body['messages'].map { |m| m['text'] }, 'no lead needed'

    sign_in @admin
    patch '/settings/whatsapp', params: { whatsapp_setting: { share_all_chats: '0' } }, headers: HTML
    refute WhatsappSetting.for(COMPANY).share_all_chats?

    sign_in @seller
    get '/inbox/whatsapp', headers: HTML
    assert_redirected_to root_path
    get '/whatsapp-chats', headers: JSON_ACCEPT
    assert_response :forbidden
  end

  test 'only an admin can turn "Everyone sees every chat" on' do
    staff = User.create!(name: 'Wa Staff', email: "wa-tm-st-#{SecureRandom.hex(3)}@example.com",
                         password: 'secret-pass-1', roles: [:staff], company_type: 'testing', created_by_id: @admin.id)
    UserPermission.where(user_id: staff.id).update_all(can_accessed: true, is_hidden: false)
    sign_in staff

    patch '/settings/whatsapp', params: { whatsapp_setting: { share_all_chats: '1' } }, headers: HTML

    assert_redirected_to root_path
    refute WhatsappSetting.where(company: COMPANY, share_all_chats: true).exists?
  end

  test 'a number whose webhook could not be checked just now is in the live ticket all the same' do
    sales = add_number('Sales')
    FakeEvolution.link(@primary.instance, phone: '923001112222')
    FakeEvolution.link(sales.instance, phone: '923001113333')
    sign_in @admin
    heard = lambda do |up|
      WhatsappLive.stub(:ensure_webhook, ->(gateway) { up.include?(gateway.instance) }) do
        get '/whatsapp-chats', params: { wa_number: 'all' }, headers: JSON_ACCEPT
      end
      WhatsappLive.streams_for_ticket(response.parsed_body.dig('live', 'ticket'))
    end

    assert_equal [@primary.instance, sales.instance].map { |i| WhatsappLive.stream(i) }.sort, heard.call([@primary.instance]).sort
    assert_empty heard.call([]), 'live updates are not set up'
  end

  test 'one live ticket hears every listed number, and events say which number' do
    sales = add_number('Sales')
    ticket = WhatsappLive.ticket_for_instances([@primary.instance, sales.instance])

    assert_equal [WhatsappLive.stream(@primary.instance), WhatsappLive.stream(sales.instance)],
                 WhatsappLive.streams_for_ticket(ticket)
    assert_nil WhatsappLive.stream_for_ticket(ticket), 'not a single-number ticket'
    assert_equal [WhatsappLive.stream(@primary.instance)], WhatsappLive.streams_for_ticket(WhatsappLive.ticket(@primary.instance))
    assert_empty WhatsappLive.streams_for_ticket('forged')

    events = WhatsappEventsEndpoint.process(sales.instance, {
      'event' => 'messages.upsert',
      'data' => { 'key' => { 'id' => SecureRandom.hex(8), 'remoteJid' => "#{@phone}@s.whatsapp.net", 'fromMe' => false },
                  'messageType' => 'conversation', 'message' => { 'conversation' => 'hi' },
                  'messageTimestamp' => Time.current.to_i }
    })
    assert_equal [sales.instance], events.map { |e| e[:instance] }
  end
end
