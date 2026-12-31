# frozen_string_literal: true

require 'test_helper'

# Inbox → WhatsApp (/inbox/whatsapp): the chat dock laid out as a full page,
# and its sidebar entry under an "Inbox" category. The chats themselves come
# from the dock's JSON endpoints, which WhatsappNumbersTest covers.
#
# Not transactional, for the same reason as WhatsappNumbersTest: User and
# UserPermission open their own pools.
class WhatsappInboxTest < ActionDispatch::IntegrationTest
  include Devise::Test::IntegrationHelpers

  self.use_transactional_tests = false

  HTML = { 'Accept' => 'text/html' }.freeze

  setup do
    Thread.current[:ar_connection_key] = :test
    FakeEvolution.start!
    @super = User.create!(name: 'Inbox Admin', email: "wa-inbox-#{SecureRandom.hex(3)}@example.com",
                          password: 'secret-pass-1', roles: [:super_admin], company_type: 'testing')
    @admin = User.create!(name: 'Inbox Manager', email: "wa-inbox-a-#{SecureRandom.hex(3)}@example.com",
                          password: 'secret-pass-1', roles: [:admin], company_type: 'testing', created_by_id: @super.id)
    @staff = User.create!(name: 'Inbox Seller', email: "wa-inbox-s-#{SecureRandom.hex(3)}@example.com",
                          password: 'secret-pass-1', roles: [:staff], company_type: 'testing', created_by_id: @super.id)
    UserPermission.where(user_id: [@super.id, @admin.id, @staff.id]).update_all(can_accessed: true, is_hidden: false)
  end

  teardown do
    FakeEvolution.stop!
    WhatsappNumber.where(company: 'test').delete_all
    conn = ActiveRecord::Base.connection
    written = (conn.tables - %w[schema_migrations ar_internal_metadata whatsapp_numbers]).select do |table|
      conn.select_value("SELECT 1 FROM #{conn.quote_table_name(table)} LIMIT 1")
    end
    conn.disable_referential_integrity do
      written.each { |table| conn.execute("DELETE FROM #{conn.quote_table_name(table)}") }
    end
  end

  test 'the inbox is the dock as a two-pane page on the Tailwind shell' do
    sign_in @super

    get '/inbox/whatsapp', headers: HTML

    assert_response :success
    assert_select 'link[href*="dashboard_tailwind"]'
    assert_select '.crm-page #wa-dock.wa-dock--page[data-layout="page"]:not([hidden])'
    assert_select '#wa-dock[data-chats-url="/whatsapp-chats"]'
    # The list pane has its own header and live dot; the conversation's header
    # sits inside the conversation pane.
    assert_select '#wa-dock [data-wa-view="list"] [data-wa-list-sub]'
    assert_select '#wa-dock [data-wa-view="list"] [data-wa-live]', 1
    assert_select '#wa-dock [data-wa-view="thread"] [data-wa-head]', 1
    assert_select '#wa-dock [data-wa-empty]'
    # Nothing floating-panel about it.
    assert_select '#wa-dock [data-wa-minimize], #wa-dock [data-wa-close], #wa-dock [data-wa-expand]', 0
    assert_select '#wa-dock[data-open-number]', 0
  end

  test '?number= opens that chat, normalised to international digits' do
    sign_in @super

    get '/inbox/whatsapp', params: { number: '0300-1234567', name: 'Ali Raza' }, headers: HTML

    assert_response :success
    assert_select '#wa-dock[data-open-number="923001234567"][data-open-name="Ali Raza"]'
  end

  test 'only users with the whole inbox may open it' do
    sign_in @staff

    get '/inbox/whatsapp', headers: HTML

    assert_redirected_to '/'
  end

  test 'the sidebar files WhatsApp under Inbox, for inbox users only' do
    sign_in @super
    get '/inbox/whatsapp', headers: HTML

    assert_select 'details.dash-cat' do |cats|
      inbox = cats.find { |c| c.at_css('summary span.flex-1')&.text&.strip == 'Inbox' }
      assert inbox, 'no Inbox category in the sidebar'
      link = inbox.at_css('a[href="/inbox/whatsapp"]')
      assert link, 'no WhatsApp entry under Inbox'
      assert_equal 'WhatsApp', link.at_css('span.flex-1').text.strip
      assert link.at_css('svg'), 'the WhatsApp entry has no icon'
      assert_includes link['class'].split, 'bg-accent-soft', 'not marked active on its own page'
      assert inbox['open'], 'Inbox is not open on its own page'
    end

    refute WhatsappChatsController.inbox?(@staff)
  end

  # Messenger shows to every admin; WhatsApp used to need a super admin, an
  # assigned number or "Everyone sees every chat".
  test 'an admin on no number has WhatsApp in the sidebar and opens the inbox' do
    sign_in @admin
    get '/settings/whatsapp', headers: HTML
    assert_response :success
    assert_select 'a[href="/inbox/whatsapp"]', { minimum: 1 }
    assert_select 'a[href="/inbox/messenger"]', { minimum: 1 }

    get '/inbox/whatsapp', headers: HTML
    assert_response :success
  end
end
