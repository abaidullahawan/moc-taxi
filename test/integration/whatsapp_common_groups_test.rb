# frozen_string_literal: true

require 'test_helper'

# "Groups in common" on the dock's contact panel (#common_groups,
# WhatsappGroupMembers): the groups a contact and the company's number are
# both in, read in the background and answered from what was kept.
#
# The gateway is FakeEvolution. Not transactional, for the same reason as
# WhatsappNumbersTest: User and UserPermission open their own pools.
class WhatsappCommonGroupsTest < ActionDispatch::IntegrationTest
  include Devise::Test::IntegrationHelpers
  include ActiveJob::TestHelper

  self.use_transactional_tests = false

  COMPANY = 'test'
  JSON_ACCEPT = { 'Accept' => 'application/json' }.freeze
  PHONE = '923001230001'
  CUSTOMER = "#{PHONE}@s.whatsapp.net"
  LID = '180055512345678@lid'
  OTHER = '923001230002@s.whatsapp.net'
  OWN = '923001112222'

  setup do
    Thread.current[:ar_connection_key] = :test
    FakeEvolution.start!
    EvolutionApi.forget_instances
    @admin = User.create!(name: 'Wa Admin', email: "wa-cg-#{SecureRandom.hex(3)}@example.com",
                          password: 'secret-pass-1', roles: [:super_admin], company_type: 'testing')
    @seller = User.create!(name: 'Wa Seller', email: "wa-cg-s-#{SecureRandom.hex(3)}@example.com",
                           password: 'secret-pass-1', roles: [:admin], company_type: 'testing', created_by_id: @admin.id)
    UserPermission.where(user_id: [@admin.id, @seller.id]).update_all(can_accessed: true, is_hidden: false)
    @number = WhatsappNumber.for_company(COMPANY).first
    FakeEvolution.link(@number.instance, phone: OWN)
    forget_marks
    FakeEvolution.groups[@number.instance].push(
      group(1, 'Drivers', [{ 'id' => LID, 'phoneNumber' => CUSTOMER }, { 'id' => "#{OWN}@s.whatsapp.net" }]),
      group(2, 'Adil Trip', [{ 'id' => LID }]), # their number hidden here
      group(3, 'Old style', [{ 'id' => CUSTOMER, 'admin' => 'admin' }]),
      group(4, 'Not theirs', [{ 'id' => OTHER }, { 'id' => "#{OWN}@s.whatsapp.net" }])
    )
  end

  teardown do
    FakeEvolution.stop!
    forget_marks if @number
    WhatsappNumber.where(company: COMPANY).delete_all
    conn = ActiveRecord::Base.connection
    written = (conn.tables - %w[schema_migrations ar_internal_metadata whatsapp_numbers]).select do |table|
      conn.select_value("SELECT 1 FROM #{conn.quote_table_name(table)} LIMIT 1")
    end
    conn.disable_referential_integrity do
      written.each { |table| conn.execute("DELETE FROM #{conn.quote_table_name(table)}") }
    end
  end

  def forget_marks
    %i[reading error].each { |kind| SharedCache.delete(WhatsappGroupMembers.mark(kind, @number.instance)) }
    WhatsappCache.store.delete(WhatsappGroupMembers.key(@number.instance))
  end

  def group(n, subject, participants)
    { 'id' => "12036300000000000#{n}@g.us", 'subject' => subject, 'size' => participants.size, 'participants' => participants }
  end

  def common(params)
    get '/whatsapp-chats/common-groups', params: params, headers: JSON_ACCEPT
    response.parsed_body
  end

  def names(params)
    common(params)['groups'].map { |g| g['name'] }
  end

  test 'the first ask starts the read, and the next has the groups' do
    sign_in @admin

    assert_enqueued_with(job: WhatsappGroupMembersJob, args: [@number.id]) do
      assert_equal({ 'groups' => [], 'reading' => true }, common(number: PHONE, jid: CUSTOMER))
    end
    assert_empty FakeEvolution.calls.select { |c| c.to_s.include?('fetchAllGroups') }, 'the page never waits on it'
    assert_no_enqueued_jobs(only: WhatsappGroupMembersJob) { common(number: PHONE) }

    perform_enqueued_jobs(only: WhatsappGroupMembersJob)
    assert FakeEvolution.called?(:get, "/group/fetchAllGroups/#{@number.instance}?getParticipants=true")

    reply = common(number: PHONE, jid: CUSTOMER)
    assert_equal false, reply['reading']
    assert_equal ['Adil Trip', 'Drivers', 'Old style'], reply['groups'].map { |g| g['name'] }
    assert_equal 2, reply['groups'].find { |g| g['name'] == 'Drivers' }['size']
    assert_not_includes response.body, 'participants'
  end

  test 'a person is found by number or by private LID alone' do
    WhatsappGroupMembers.read!(@number)
    sign_in @admin

    all = ['Adil Trip', 'Drivers', 'Old style']
    assert_equal all, names(number: PHONE)
    assert_equal all, names(jid: CUSTOMER)
    assert_equal all, names(jid: LID)
    assert_equal ['Not theirs'], names(jid: OTHER)
    assert_empty names(number: '923009999999')
    assert_empty names(number: OWN), 'our own number is in every group'
    assert_empty names({})
  end

  test 'old lists still answer while they are read again' do
    WhatsappGroupMembers.read!(@number)
    FakeEvolution.groups[@number.instance].pop(2)
    sign_in @admin

    travel WhatsappGroupMembers::FRESH_FOR + 1.minute do
      reply = common(number: PHONE)
      assert_equal true, reply['reading']
      assert_equal 3, reply['groups'].size

      perform_enqueued_jobs(only: WhatsappGroupMembersJob)
      reply = common(number: PHONE)
      assert_equal false, reply['reading']
      assert_equal ['Adil Trip', 'Drivers'], reply['groups'].map { |g| g['name'] }
    end
  end

  test 'a failed read says so, and is not tried again at once' do
    sign_in @admin
    common(number: PHONE)
    FakeEvolution.stop!
    WhatsappGroupMembers.read!(@number)
    FakeEvolution.start!

    assert_no_enqueued_jobs(only: WhatsappGroupMembersJob) { common(number: PHONE) }
    assert_response :service_unavailable
    assert response.parsed_body['error'].present?
  end

  test 'only the whole inbox sees common groups' do
    WhatsappGroupMembers.read!(@number)
    sign_in @seller

    common(number: PHONE)

    assert_response :forbidden
  end
end
