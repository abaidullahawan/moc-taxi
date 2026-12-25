# frozen_string_literal: true

require 'test_helper'

# Our messages that WhatsApp handed over late, in a catch-up batch stamped
# with the minute it arrived (WhatsappLateBatches): the thread marks them
# late: true, so the dock can move a reply after what it quotes and say the
# rest were sent earlier. A broadcast (one text to many chats) and the app's
# own sends are not a batch. Not transactional, as WhatsappEditDeleteSearchTest.
class WhatsappLateBatchesTest < ActionDispatch::IntegrationTest
  include Devise::Test::IntegrationHelpers

  self.use_transactional_tests = false

  COMPANY = 'test'

  setup do
    Thread.current[:ar_connection_key] = :test
    FakeEvolution.start!
    EvolutionApi.forget_instances
    @admin = User.create!(name: 'Wa Admin', email: "wa-late-#{SecureRandom.hex(3)}@example.com",
                          password: 'secret-pass-1', roles: [:super_admin], company_type: 'testing')
    UserPermission.where(user_id: @admin.id).update_all(can_accessed: true, is_hidden: false)
    @number = WhatsappNumber.for_company(COMPANY).first
    FakeEvolution.link(@number.instance, phone: '923001112222')
    @jid = "92300#{rand(1_000_000..9_999_999)}@s.whatsapp.net"
    # A minute of its own, so no earlier run's cached answer is read.
    @burst = Time.current.utc.beginning_of_minute - rand(2_000..200_000).minutes
    @minutes = []
    sign_in @admin
  end

  teardown do
    FakeEvolution.stop!
    @minutes.each { |m| WhatsappCache.store.delete("whatsapp-late/#{@number.instance}/#{m.to_i}") } if @number
    WhatsappMessage.where(company: COMPANY).delete_all
    WhatsappNumber.where(company: COMPANY).delete_all
    conn = ActiveRecord::Base.connection
    written = (conn.tables - %w[schema_migrations ar_internal_metadata whatsapp_numbers]).select do |table|
      conn.select_value("SELECT 1 FROM #{conn.quote_table_name(table)} LIMIT 1")
    end
    conn.disable_referential_integrity do
      written.each { |table| conn.execute("DELETE FROM #{conn.quote_table_name(table)}") }
    end
  end

  # count of our messages in minute, to as many other chats, as the webhook
  # keeps them. same_text: a broadcast. by_app: sent from the dock.
  def sent_in(minute, count, same_text: false, by_app: false)
    @minutes << minute
    now = Time.current
    rows = count.times.map do |i|
      { company: COMPANY, whatsapp_number_id: @number.id, instance: @number.instance,
        message_id: "B#{SecureRandom.hex(8).upcase}", remote_jid: format('92311%07d@s.whatsapp.net', i),
        from_me: true, body: same_text ? 'Eid Mubarak from AAZ' : "Reply number #{i}",
        sent_by_user_id: (@admin.id if by_app), status: 'sent', sent_at: minute + (i % 60).seconds,
        created_at: now, updated_at: now }
    end
    WhatsappMessage.insert_all(rows)
  end

  def thread
    get '/whatsapp-chats/messages', params: { jid: @jid }, headers: { 'Accept' => 'application/json' }
    assert_response :success
    response.parsed_body['messages'].to_h { |m| [m['id'], m['late']] }
  end

  def our_message(id, at:, from_me: true)
    FakeEvolution.add_message(@number.instance, @jid, text: "text #{id}", at: at, from_me: from_me, id: id)
  end

  test 'our messages in a catch-up minute are marked late, the rest are not' do
    sent_in(@burst, 40)
    @minutes << (@burst - 3.days).beginning_of_minute
    our_message('REAL', at: @burst - 3.days)
    our_message('THEIRS', at: @burst - 3.days + 1.minute, from_me: false)
    our_message('LATE', at: @burst + 20.seconds)

    assert_equal({ 'REAL' => nil, 'THEIRS' => nil, 'LATE' => true }, thread)
  end

  test 'a broadcast of one text is not a catch-up batch' do
    sent_in(@burst, 40, same_text: true)
    our_message('MINE', at: @burst + 5.seconds)

    assert_nil thread['MINE']
  end

  test 'messages sent from the app are not a catch-up batch' do
    sent_in(@burst, 40, by_app: true)
    our_message('MINE', at: @burst + 5.seconds)

    assert_nil thread['MINE']
  end

  test 'a busy minute below the threshold is not a catch-up batch' do
    sent_in(@burst, WhatsappLateBatches::MIN - 5)
    our_message('MINE', at: @burst + 5.seconds)

    assert_nil thread['MINE']
  end
end
