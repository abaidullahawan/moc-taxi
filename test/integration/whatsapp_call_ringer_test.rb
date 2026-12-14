# frozen_string_literal: true

require 'test_helper'

# Incoming WhatsApp calls ring on every page (layouts/shared/_whatsapp_call_ringer,
# WhatsappCallRingerHelper): only for users who may take any call, only in a
# company with the Cloud API pilot on and an official number, listening on
# that number's own live stream.
#
# Not transactional, like WhatsappNumbersTest.
class WhatsappCallRingerTest < ActionDispatch::IntegrationTest
  include Devise::Test::IntegrationHelpers

  self.use_transactional_tests = false

  COMPANY = 'test'
  HTML = { 'Accept' => 'text/html' }.freeze
  PNID = '990000555'

  setup do
    Thread.current[:ar_connection_key] = :test
    FakeEvolution.start!
    @admin = User.create!(name: 'Ring Admin', email: "ring-admin-#{SecureRandom.hex(3)}@example.com",
                          password: 'secret-pass-1', roles: [:super_admin], company_type: 'testing')
    @seller = User.create!(name: 'Ring Seller', email: "ring-seller-#{SecureRandom.hex(3)}@example.com",
                           password: 'secret-pass-1', roles: [:admin], company_type: 'testing', created_by_id: @admin.id)
    UserPermission.where(user_id: [@admin.id, @seller.id]).update_all(can_accessed: true, is_hidden: false)
    @setting = WhatsappSetting.create!(company: COMPANY, cloud_api_enabled: true)
    @number = WhatsappNumber.create!(company: COMPANY, label: 'Official', provider: 'cloud', phone_number_id: PNID,
                                     waba_id: '880000555', instance: "cloud-#{PNID}", access_token: 't', is_default: true)
  end

  teardown do
    FakeEvolution.stop!
    WhatsappNumber.where(company: COMPANY).delete_all
    WhatsappSetting.where(company: COMPANY).delete_all
    WhatsappCallRingerHelper.forget(COMPANY)
    conn = ActiveRecord::Base.connection
    written = (conn.tables - %w[schema_migrations ar_internal_metadata whatsapp_numbers]).select do |table|
      conn.select_value("SELECT 1 FROM #{conn.quote_table_name(table)} LIMIT 1")
    end
    conn.disable_referential_integrity do
      written.each { |table| conn.execute("DELETE FROM #{conn.quote_table_name(table)}") }
    end
  end

  def ringer_config
    node = css_select('#wr-call-config').first
    node && JSON.parse(node.text)
  end

  test 'a super admin hears the official number\'s calls on any page' do
    sign_in @admin
    get '/settings/whatsapp', headers: HTML

    assert_response :success
    config = ringer_config
    assert config, 'the ringer is on the page'
    assert_equal '/inbox/whatsapp', config['inbox']
    number = config['numbers'].sole
    assert_equal @number.id, number['id']
    assert_equal WhatsappLive.stream(@number.instance), WhatsappLive.stream_for_ticket(number['ticket']),
                 'it listens on the number\'s own stream'
    assert_equal "/whatsapp-chats/calls/ringing?wa_number=#{@number.id}", number['ringing']
    assert_equal "/whatsapp-chats/calls/CALL_ID/reject?wa_number=#{@number.id}", number['reject']
    # Answer takes the call on this page, so the panel has the whole call's steps.
    assert_equal "/whatsapp-chats/calls/CALL_ID/answer?wa_number=#{@number.id}", number['answer']
    assert_equal "/whatsapp-chats/calls/CALL_ID/accept?wa_number=#{@number.id}", number['accept']
    assert_equal "/whatsapp-chats/calls/CALL_ID/hangup?wa_number=#{@number.id}", number['hangup']
    assert_select '[data-wr-root] [data-wr-call][hidden]', 1
  end

  test 'nothing rings for users who cannot take every call, or outside the pilot' do
    sign_in @seller
    get '/settings/whatsapp', headers: HTML
    assert_nil ringer_config

    sign_in @admin
    @setting.update!(cloud_api_enabled: false) # clears the cached list (WhatsappSetting#after_commit)
    get '/settings/whatsapp', headers: HTML
    assert_nil ringer_config

    @setting.update!(cloud_api_enabled: true)
    @number.update!(provider: 'evolution', phone_number_id: nil, waba_id: nil, instance: 'mocpos-test-ring')
    get '/settings/whatsapp', headers: HTML
    assert_nil ringer_config, 'only official numbers ring'
  end
end
