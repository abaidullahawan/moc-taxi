# frozen_string_literal: true

require 'test_helper'

# Official WhatsApp numbers (WhatsApp Cloud API): Meta's webhooks become saved
# messages and ticks for companies in the pilot only, the client answers like
# Evolution (chat list and history from the app's own copy), and Meta's
# refusals read as sentences. Meta itself is never called (FakeMetaWhatsapp).
#
# Not transactional: WhatsappMessage, WhatsappNumber and WhatsappSetting each
# open their own pool, which the test transaction does not cover.
class WhatsappCloudTest < ActiveSupport::TestCase
  self.use_transactional_tests = false

  COMPANY = 'test_wa_cloud_company'
  PNID = '555000111'
  CUSTOMER = '923001234567'
  JID = "#{CUSTOMER}@s.whatsapp.net".freeze

  setup do
    FakeMetaWhatsapp.start!
    @saved_secret = ENV['META_APP_SECRET']
    ENV.delete('META_APP_SECRET')
    @setting = WhatsappSetting.create!(company: COMPANY, cloud_api_enabled: true)
    @number = WhatsappNumber.create!(company: COMPANY, label: 'Official', provider: 'cloud', phone_number_id: PNID,
                                     waba_id: '777000111', instance: WhatsappNumber.cloud_instance_name(PNID),
                                     access_token: 'secret-token', phone: '923056270409', is_default: true)
  end

  teardown do
    FakeMetaWhatsapp.stop!
    @saved_secret ? ENV['META_APP_SECRET'] = @saved_secret : ENV.delete('META_APP_SECRET')
    WhatsappMessage.where(company: COMPANY).delete_all
    WhatsappNumber.where(company: COMPANY).delete_all
    WhatsappSetting.where(company: COMPANY).delete_all
  end

  # value: the change's value (messages / statuses / contacts); opts: :pnid.
  def webhook(value, opts = {})
    value = { 'messaging_product' => 'whatsapp', 'metadata' => { 'phone_number_id' => opts.fetch(:pnid, PNID) } }.merge(value)
    { 'object' => 'whatsapp_business_account',
      'entry' => [{ 'id' => '777000111', 'changes' => [{ 'field' => 'messages', 'value' => value }] }] }
  end

  def incoming(id, text, at: Time.current, name: 'Ali Khan')
    webhook('contacts' => [{ 'wa_id' => CUSTOMER, 'profile' => { 'name' => name } }],
            'messages' => [{ 'from' => CUSTOMER, 'id' => id, 'timestamp' => at.to_i.to_s, 'type' => 'text', 'text' => { 'body' => text } }])
  end

  def sent_ok(id)
    FakeMetaWhatsapp.answer(%r{/#{PNID}/messages\z}, { 'messages' => [{ 'id' => id }], 'contacts' => [{ 'wa_id' => CUSTOMER }] })
  end

  test 'a customer message to an official number is saved as the chat dock reads it' do
    assert_equal 1, WhatsappCloudEvents.capture(incoming('wamid.IN1', 'Salam, price?'))

    row = WhatsappMessage.find_by!(instance: @number.instance, message_id: 'wamid.IN1')
    assert_equal 'Salam, price?', row.body
    assert_equal CUSTOMER, row.phone
    assert_equal JID, row.remote_jid
    assert_equal 'Ali Khan', row.push_name
    refute row.from_me
    assert_equal @number.id, row.whatsapp_number_id
  end

  test 'nothing is kept when the company is not in the pilot, or the number is not an official one' do
    @setting.update!(cloud_api_enabled: false)
    assert_equal 0, WhatsappCloudEvents.capture(incoming('wamid.IN2', 'hi'))

    @setting.update!(cloud_api_enabled: true)
    assert_equal 0, WhatsappCloudEvents.capture(webhook({ 'messages' => [{ 'from' => CUSTOMER, 'id' => 'x', 'type' => 'text', 'text' => { 'body' => 'hi' } }] }, pnid: '999'))
    assert_equal 0, WhatsappMessage.where(company: COMPANY).count
  end

  test 'a sticker goes as a sticker, and only as WebP' do
    FakeMetaWhatsapp.answer(%r{/#{PNID}/media\z}, { 'id' => 'MEDIA9' })
    sent_ok('wamid.STICKER')
    webp = "RIFF\x00\x00\x00\x00WEBPdata".b

    record = @number.gateway.send_sticker(number: JID, data: webp, quoted: { key: { id: 'wamid.IN1' } })
    body = FakeMetaWhatsapp.calls.last[:body]
    assert_equal ['sticker', { 'id' => 'MEDIA9' }], body.values_at('type', 'sticker')
    assert_equal({ 'message_id' => 'wamid.IN1' }, body['context'])
    assert_equal 'sticker', record['stored'][:kind]

    error = assert_raises(EvolutionApi::Error) { @number.gateway.send_sticker(number: JID, data: "\x89PNG bytes here".b) }
    assert_match(/WebP/, error.message)
  end

  test 'a PDF sent as a reply names the message it answers' do
    sent_ok('wamid.OUTPDF')
    FakeMetaWhatsapp.answer(%r{/#{PNID}/media\z}, { 'id' => 'MEDIA1' })
    send_pdf = lambda do |**options|
      @number.gateway.send_media(number: JID, data: '%PDF-1.4', mimetype: 'application/pdf', file_name: 'invoice.pdf', **options)
      FakeMetaWhatsapp.calls.last[:body]
    end

    body = send_pdf.call(quoted: { key: { id: 'wamid.IN1' } })
    assert_equal({ 'message_id' => 'wamid.IN1' }, body['context'])
    assert_equal 'MEDIA1', body.dig('document', 'id')
    assert_not send_pdf.call.key?('context')
  end

  test 'a photo keeps its media id, and the file is fetched from Meta by it' do
    WhatsappCloudEvents.capture(webhook('messages' => [{
      'from' => CUSTOMER, 'id' => 'wamid.IMG', 'timestamp' => Time.current.to_i.to_s, 'type' => 'image',
      'image' => { 'id' => 'MEDIA1', 'mime_type' => 'image/jpeg', 'caption' => 'Plot map' }
    }]))
    row = WhatsappMessage.find_by!(instance: @number.instance, message_id: 'wamid.IMG')
    assert_equal '📷 Plot map', row.body
    assert row.media
    assert_equal 'image', row.kind
    assert_equal 'MEDIA1', row.media_ref

    FakeMetaWhatsapp.answer(%r{/MEDIA1\z}, { 'url' => 'https://lookaside.fbsbx.com/whatsapp/MEDIA1', 'mime_type' => 'image/jpeg' })
    FakeMetaWhatsapp.answer(%r{/whatsapp/MEDIA1\z}, 'JPEGBYTES')
    file = @number.gateway.media('wamid.IMG')
    assert_equal 'JPEGBYTES', Base64.decode64(file['base64'])
    assert_equal 'image/jpeg', file['mimetype']
    assert(FakeMetaWhatsapp.calls.all? { |c| c[:auth] == 'Bearer secret-token' })
  end

  test 'a text goes out through Meta and is kept with who sent it' do
    sent_ok('wamid.OUT1')
    sent = @number.gateway.send_text(number: JID, text: 'Walaikum salam')
    WhatsappMessage.store(@number, sent, sent_by: 42)

    call = FakeMetaWhatsapp.calls.last
    assert_equal 'POST', call[:method]
    assert_equal CUSTOMER, call[:body]['to']
    assert_equal({ 'preview_url' => false, 'body' => 'Walaikum salam' }, call[:body]['text'])

    row = WhatsappMessage.find_by!(instance: @number.instance, message_id: 'wamid.OUT1')
    assert row.from_me
    assert_equal 'Walaikum salam', row.body
    assert_equal 42, row.sent_by_user_id
    assert_equal 'pending', row.status
  end

  test 'ticks only move forward, and a failed message is only logged' do
    sent_ok('wamid.OUT2')
    WhatsappMessage.store(@number, @number.gateway.send_text(number: CUSTOMER, text: 'Hello'))
    tick = ->(status) { WhatsappCloudEvents.capture(webhook('statuses' => [{ 'id' => 'wamid.OUT2', 'status' => status, 'recipient_id' => CUSTOMER }])) }

    tick.call('read')
    tick.call('delivered')
    assert_equal 'read', WhatsappMessage.find_by!(message_id: 'wamid.OUT2').status

    WhatsappCloudEvents.capture(webhook('statuses' => [{ 'id' => 'wamid.OUT2', 'status' => 'failed', 'recipient_id' => CUSTOMER,
                                                          'errors' => [{ 'code' => 131_047, 'title' => 'Re-engagement message' }] }]))
    assert_equal 'read', WhatsappMessage.find_by!(message_id: 'wamid.OUT2').status
  end

  test 'the chat list and history come from the app’s own copy, shaped like Evolution’s' do
    WhatsappCloudEvents.capture(incoming('wamid.A', 'First question', at: 10.minutes.ago))
    sent_ok('wamid.B')
    WhatsappMessage.store(@number, @number.gateway.send_text(number: CUSTOMER, text: 'Our answer'))
    WhatsappCloudEvents.capture(incoming('wamid.C', 'Second question', at: 1.minute.from_now))

    chats = WhatsappInbox.chats(@number.gateway.chats)
    assert_equal 1, chats.size
    # Not in the CRM: listed by number, their WhatsApp name beside it.
    assert_equal "+#{CUSTOMER}", chats.first[:name]
    assert_equal 'Ali Khan', chats.first[:push_name]
    assert_equal CUSTOMER, chats.first[:phone]
    assert_equal 'Second question', chats.first[:preview]
    assert_equal 1, chats.first[:unread]

    thread = WhatsappInbox.messages(@number.gateway.messages(JID))
    assert_equal ['First question', 'Our answer', 'Second question'], thread.map { |m| m[:text] }
    assert_equal [false, true, false], thread.map { |m| m[:from_me] }
    assert(thread.all? { |m| m[:author].nil? })
  end

  test 'Meta’s refusals read as sentences, and are rescued like gateway errors' do
    FakeMetaWhatsapp.answer(%r{/messages\z}, [400, { 'error' => { 'code' => 131_047, 'message' => 'Re-engagement message' } }])
    error = assert_raises(WhatsappCloudApi::Error) { @number.gateway.send_text(number: CUSTOMER, text: 'Hello again') }
    assert_kind_of EvolutionApi::Error, error
    assert_match(/24 hours/, error.message)
    assert_equal 131_047, error.code
  end

  test 'templates: only approved ones, with their blanks counted, sent with the blanks filled' do
    FakeMetaWhatsapp.answer(%r{/777000111/message_templates\z}, { 'data' => [
      { 'name' => 'lead_followup', 'language' => 'en', 'status' => 'APPROVED', 'category' => 'UTILITY',
        'components' => [{ 'type' => 'BODY', 'text' => 'Hi {{1}}, thanks for your enquiry about {{2}}. This is {{3}}.' }] },
      { 'name' => 'promo', 'language' => 'en', 'status' => 'PENDING', 'components' => [] }
    ] })
    templates = @number.gateway.templates
    assert_equal ['lead_followup'], templates.map { |t| t[:name] }
    assert_equal 3, templates.first[:params]

    sent_ok('wamid.TPL')
    sent = @number.gateway.send_template(number: CUSTOMER, name: 'lead_followup', language: 'en',
                                         body_params: ['Ali', 'a plot in DHA', 'Sara'], preview: 'Hi Ali, …')
    template = FakeMetaWhatsapp.calls.last[:body]['template']
    assert_equal 'lead_followup', template['name']
    assert_equal({ 'code' => 'en' }, template['language'])
    assert_equal(%w[Ali a\ plot\ in\ DHA Sara], template['components'].first['parameters'].map { |p| p['text'] })
    assert_equal 'Hi Ali, …', sent['stored'][:text]
  end

  test 'the Meta webhook URL hands WhatsApp events over once the signature checks out' do
    ENV['META_APP_SECRET'] = 'test-app-secret'
    body = incoming('wamid.HOOK', 'Via the webhook').to_json
    signature = "sha256=#{OpenSSL::HMAC.hexdigest('SHA256', 'test-app-secret', body)}"
    env = Rack::MockRequest.env_for(FacebookLeadsEndpoint::PATH, method: 'POST', input: body,
                                                                 'CONTENT_TYPE' => 'application/json',
                                                                 'HTTP_X_HUB_SIGNATURE_256' => signature)
    status, = FacebookLeadsEndpoint.call(env)
    assert_equal 200, status
    assert WhatsappMessage.exists?(instance: @number.instance, message_id: 'wamid.HOOK')

    bad = Rack::MockRequest.env_for(FacebookLeadsEndpoint::PATH, method: 'POST', input: body,
                                                                 'CONTENT_TYPE' => 'application/json',
                                                                 'HTTP_X_HUB_SIGNATURE_256' => 'sha256=forged')
    assert_equal 401, FacebookLeadsEndpoint.call(bad).first
  end

  test 'an official number needs Meta’s ids and a token, and keeps the token encrypted' do
    number = WhatsappNumber.new(company: COMPANY, label: 'Second', provider: 'cloud', instance: 'cloud-x')
    refute number.valid?
    assert number.errors[:phone_number_id].any?
    assert number.errors[:waba_id].any?
    assert number.errors[:access_token_ciphertext].any?

    refute_includes @number.reload.access_token_ciphertext, 'secret-token'
    assert_equal 'secret-token', @number.access_token
    assert_instance_of WhatsappCloudApi, @number.gateway
    assert_equal 'open', @number.gateway.state
  end
end
