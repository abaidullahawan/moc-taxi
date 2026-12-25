# frozen_string_literal: true

require 'test_helper'

# Message templates of an official number (WhatsappCloudTemplatesController,
# WhatsappCloudTemplate): listed from Meta, new ones checked against Meta's
# rules and sent for review, deleted by name. Meta is FakeMetaWhatsapp.
#
# Not transactional, like WhatsappNumbersTest.
class WhatsappCloudTemplatesTest < ActionDispatch::IntegrationTest
  include Devise::Test::IntegrationHelpers

  self.use_transactional_tests = false

  COMPANY = 'test'
  HTML = { 'Accept' => 'text/html' }.freeze
  JSON_ACCEPT = { 'Accept' => 'application/json' }.freeze
  WABA = '880000333'
  PNID = '990000333'

  setup do
    Thread.current[:ar_connection_key] = :test
    FakeEvolution.start!
    FakeMetaWhatsapp.start!
    @admin = User.create!(name: 'Tpl Admin', email: "tpl-admin-#{SecureRandom.hex(3)}@example.com",
                          password: 'secret-pass-1', roles: [:super_admin], company_type: 'testing')
    UserPermission.where(user_id: @admin.id).update_all(can_accessed: true, is_hidden: false)
    WhatsappSetting.create!(company: COMPANY, cloud_api_enabled: true)
    @number = WhatsappNumber.create!(company: COMPANY, label: 'Official', provider: 'cloud', phone_number_id: PNID,
                                     waba_id: WABA, instance: "cloud-#{PNID}", access_token: 'tpl-token', is_default: true)
    @url = "/settings/whatsapp/numbers/#{@number.id}/meta-templates"
  end

  teardown do
    FakeEvolution.stop!
    FakeMetaWhatsapp.stop!
    WhatsappNumber.where(company: COMPANY).delete_all
    WhatsappSetting.where(company: COMPANY).delete_all
    conn = ActiveRecord::Base.connection
    written = (conn.tables - %w[schema_migrations ar_internal_metadata whatsapp_numbers]).select do |table|
      conn.select_value("SELECT 1 FROM #{conn.quote_table_name(table)} LIMIT 1")
    end
    conn.disable_referential_integrity do
      written.each { |table| conn.execute("DELETE FROM #{conn.quote_table_name(table)}") }
    end
  end

  def form(overrides = {})
    { template: { name: 'Payment Reminder', category: 'UTILITY', language: 'en',
                  body: 'Hi {{1}}, your payment of Rs {{2}} is due. Reply if you have questions.',
                  footer: 'Aaz Estate', examples: %w[Ali 25000] }.merge(overrides) }
  end

  test 'the rules Meta would refuse are caught first' do
    ok = WhatsappCloudTemplate.new(form[:template])
    assert ok.valid?, ok.errors.full_messages.to_sentence
    assert_equal 'payment_reminder', ok.name
    assert_equal [{ type: 'BODY', text: form[:template][:body], example: { body_text: [%w[Ali 25000]] } },
                  { type: 'FOOTER', text: 'Aaz Estate' }], ok.components

    gap = WhatsappCloudTemplate.new(form[:template].merge(body: 'Hi {{1}}, due on {{3}} please.'))
    refute gap.valid?
    assert_match(/without gaps/, gap.errors.full_messages.to_sentence)

    edge = WhatsappCloudTemplate.new(form[:template].merge(body: '{{1}}, your payment of Rs {{2}}.'))
    refute edge.valid?
    assert_match(/cannot start or end/, edge.errors.full_messages.to_sentence)

    unsampled = WhatsappCloudTemplate.new(form[:template].merge(examples: ['Ali', '']))
    refute unsampled.valid?
    assert_match(/sample value for each of the 2/, unsampled.errors.full_messages.to_sentence)

    plain = WhatsappCloudTemplate.new(form[:template].merge(body: 'Our office is closed on Friday.', examples: nil, footer: ''))
    assert plain.valid?
    assert_equal [{ type: 'BODY', text: 'Our office is closed on Friday.' }], plain.components
  end

  test 'the card lists every template with its status from Meta' do
    FakeMetaWhatsapp.answer(%r{/#{WABA}/message_templates\z}, { 'data' => [
      { 'name' => 'lead_followup', 'language' => 'en', 'status' => 'APPROVED', 'category' => 'UTILITY',
        'components' => [{ 'type' => 'BODY', 'text' => 'Hi {{1}}' }], 'rejected_reason' => 'NONE' },
      { 'name' => 'big_sale', 'language' => 'en', 'status' => 'REJECTED', 'category' => 'MARKETING',
        'components' => [{ 'type' => 'BODY', 'text' => 'Sale!' }, { 'type' => 'FOOTER', 'text' => 'Shop' }],
        'rejected_reason' => 'INVALID_FORMAT' }
    ] })
    sign_in @admin

    get '/settings/whatsapp', headers: HTML
    assert_select "[data-wa-mt][data-url='#{@url}']", 1
    assert_select "dialog#wa-mt-new-#{@number.id} textarea[name='template[body]']", 1

    get @url, headers: JSON_ACCEPT
    rows = response.parsed_body['templates']
    assert_equal %w[big_sale lead_followup], rows.map { |t| t['name'] }
    assert_equal 'INVALID_FORMAT', rows.first['rejected_reason']
    assert_equal 'Shop', rows.first['footer']
    assert_nil rows.last['rejected_reason']
  end

  test 'a new template goes to Meta for review and the dock forgets its cached list' do
    FakeMetaWhatsapp.answer(%r{/#{WABA}/message_templates\z}, { 'id' => '123', 'status' => 'PENDING', 'category' => 'UTILITY' })
    WhatsappCache.store.write("whatsapp-cloud-templates/#{@number.instance}", [{ name: 'old' }])
    sign_in @admin

    post @url, params: form, headers: HTML

    assert_redirected_to '/settings/whatsapp#wa-meta-templates'
    assert_match(/sent to Meta for review/, flash[:notice])
    sent = FakeMetaWhatsapp.calls.find { |c| c[:method] == 'POST' }
    assert_equal 'payment_reminder', sent[:body]['name']
    assert_equal 'UTILITY', sent[:body]['category']
    assert_equal [%w[Ali 25000]], sent[:body]['components'].first.dig('example', 'body_text')
    assert_nil WhatsappCache.store.read("whatsapp-cloud-templates/#{@number.instance}")
  end

  test 'a template breaking the rules never reaches Meta, and Meta\'s own refusal is shown' do
    sign_in @admin
    post @url, params: form(body: '{{1}} is due'), headers: HTML
    assert_match(/cannot start or end/, flash[:alert])
    assert_empty FakeMetaWhatsapp.calls

    FakeMetaWhatsapp.answer(%r{/#{WABA}/message_templates\z},
                            [400, { 'error' => { 'code' => 100, 'error_user_msg' => 'There is already English content for this template.' } }])
    post @url, params: form, headers: HTML
    assert_match(/already English content/, flash[:alert])
  end

  test 'deleting removes the template on Meta by name' do
    FakeMetaWhatsapp.answer(%r{/#{WABA}/message_templates\z}, { 'success' => true })
    sign_in @admin

    delete "#{@url}?name=payment_reminder", headers: JSON_ACCEPT

    assert_response :success
    call = FakeMetaWhatsapp.calls.sole
    assert_equal 'DELETE', call[:method]
    assert_equal 'payment_reminder', call[:query]['name']

    delete "#{@url}?name=Bad%20Name", headers: JSON_ACCEPT
    assert_response :unprocessable_entity
  end

  test 'only this company\'s official numbers, and only in the pilot' do
    other = WhatsappNumber.create!(company: 'someone_else', label: 'Theirs', provider: 'cloud', phone_number_id: '990000444',
                                   waba_id: '880000444', instance: 'cloud-990000444', access_token: 'x')
    sign_in @admin

    get "/settings/whatsapp/numbers/#{other.id}/meta-templates", headers: JSON_ACCEPT
    assert_response :not_found

    WhatsappSetting.where(company: COMPANY).update_all(cloud_api_enabled: false)
    get @url, headers: JSON_ACCEPT
    assert_response :not_found
    assert_empty FakeMetaWhatsapp.calls
  ensure
    other&.delete
  end
end
