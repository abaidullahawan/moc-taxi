# frozen_string_literal: true

require 'test_helper'

# Saved WhatsApp media in the chat dock and on Settings → WhatsApp: a file
# opened is saved and, once saved, served from the store even after
# WhatsApp has dropped it; a file sent from the dock is saved under its new
# message; forwarding uses the saved copy; the Saved media card starts and
# pauses "Save older media". FakeEvolution is the gateway; the store is this
# test's own folder. Not transactional, as WhatsappForwardTest.
class WhatsappSavedMediaTest < ActionDispatch::IntegrationTest
  include Devise::Test::IntegrationHelpers

  self.use_transactional_tests = false

  COMPANY = 'test'
  JSON_HEADERS = { 'Accept' => 'application/json', 'Content-Type' => 'application/json' }.freeze
  CHAT = '923007778888@s.whatsapp.net'

  setup do
    @saved_env = ENV.to_h.slice('WHATSAPP_MEDIA_STORE')
    ENV['WHATSAPP_MEDIA_STORE'] = 'disk'
    @dir = Dir.mktmpdir('wa-media')
    WhatsappMediaStore.root = @dir
    Thread.current[:ar_connection_key] = :test
    FakeEvolution.start!
    EvolutionApi.forget_instances
    @admin = User.create!(name: 'Wa Admin', email: "wa-media-#{SecureRandom.hex(3)}@example.com",
                          password: 'secret-pass-1', roles: [:super_admin], company_type: 'testing')
    UserPermission.where(user_id: @admin.id).update_all(can_accessed: true, is_hidden: false)
    @number = WhatsappNumber.for_company(COMPANY).first
    FakeEvolution.link(@number.instance, phone: '923001112222')
    sign_in @admin
  end

  teardown do
    # Spooled bytes of saves this test queued but did not run.
    enqueued_jobs.each do |job|
      spool = job[:args][2] if job[:job] == WhatsappMediaSaveJob
      FileUtils.rm_f(spool) if WhatsappMediaFile.spooled?(spool)
    end
    FakeEvolution.stop!
    ENV.delete('WHATSAPP_MEDIA_STORE')
    @saved_env.each { |k, v| ENV[k] = v }
    WhatsappMediaStore.root = nil
    FileUtils.rm_rf(@dir)
    WhatsappMediaFile.where(company: COMPANY).delete_all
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

  def on_whatsapp(id, bytes, mime, name = nil)
    FakeEvolution.media_files[id] = { 'base64' => Base64.strict_encode64(bytes), 'mimetype' => mime, 'fileName' => name }.compact
  end

  def gateway_fetches
    FakeEvolution.calls.count { |verb, path| verb == :post && path.include?('getBase64') }
  end

  test 'a file opened is saved, then served from the store after WhatsApp has dropped it' do
    on_whatsapp('MSGOPEN00001', '%PDF-1.4 site plan', 'application/pdf', 'Site plan.pdf')
    get '/whatsapp-chats/file/MSGOPEN00001'
    assert_response :success
    assert_equal '%PDF-1.4 site plan', response.body
    spool = enqueued_jobs.find { |j| j[:job] == WhatsappMediaSaveJob }[:args][2]
    assert_equal '%PDF-1.4 site plan', File.binread(spool), 'the bytes already fetched are handed to the job'
    perform_enqueued_jobs(only: WhatsappMediaSaveJob)
    row = WhatsappMediaFile.found(@number.instance, 'MSGOPEN00001')
    assert_equal ['application/pdf', 'Site plan.pdf'], [row.content_type, row.file_name]
    refute File.exist?(spool)

    FakeEvolution.media_files.delete('MSGOPEN00001')
    before = gateway_fetches
    get '/whatsapp-chats/file/MSGOPEN00001'
    assert_response :success
    assert_equal '%PDF-1.4 site plan', response.body
    assert_equal 'application/pdf', response.media_type
    assert_match(/inline; filename="Site plan.pdf"/, response.headers['Content-Disposition'])
    assert_equal before, gateway_fetches, 'WhatsApp was not asked again'
  end

  test 'a saved file missing from the store is fetched from WhatsApp again' do
    on_whatsapp('MSGMISS00001', 'photo-bytes', 'image/webp')
    perform_enqueued_jobs(only: WhatsappMediaSaveJob) { get '/whatsapp-chats/file/MSGMISS00001' }
    FileUtils.rm_rf(Dir.glob(File.join(@dir, '*')))
    get '/whatsapp-chats/file/MSGMISS00001'
    assert_response :success
    assert_equal 'photo-bytes', response.body
  end

  test 'a PDF sent from the dock is saved under its new message' do
    pdf = Rack::Test::UploadedFile.new(StringIO.new("%PDF-1.4\n%%EOF"), 'application/pdf', true, original_filename: 'invoice.pdf')
    perform_enqueued_jobs(only: WhatsappMediaSaveJob) do
      post '/whatsapp-chats/media', params: { jid: CHAT, file: pdf }, headers: { 'Accept' => 'application/json' }
    end
    assert_response :success
    row = WhatsappMediaFile.found(@number.instance, response.parsed_body['id'])
    assert_equal ["%PDF-1.4\n%%EOF", 'invoice.pdf', 'document', CHAT], [row.read, row.file_name, row.kind, row.chat_jid]
  end

  test 'forwarding uses the saved copy when WhatsApp no longer has the file' do
    on_whatsapp('MSGFWD000009', 'saved-video', 'video/mp4', 'tour.mp4')
    perform_enqueued_jobs(only: WhatsappMediaSaveJob) { get '/whatsapp-chats/file/MSGFWD000009' }
    FakeEvolution.media_files.delete('MSGFWD000009')

    post '/whatsapp-chats/forward', params: { jid: CHAT, id: 'MSGFWD000009', kind: 'video', text: '🎥 Video' }.to_json,
                                    headers: JSON_HEADERS
    assert_response :success
    sent = FakeEvolution.media_sent.last
    assert_equal [Base64.strict_encode64('saved-video'), 'video', 'tour.mp4'], sent.values_at('media', 'mediatype', 'fileName')
  end

  test 'the Saved media card shows what is kept, and starts and pauses saving older media' do
    WhatsappMediaFile.keep!(@number, 'MSGCARD00001', 'pdf-bytes', mime: 'application/pdf')
    get '/settings/whatsapp'
    assert_response :success
    assert_select '#wa-media .crm-badge', text: 'this server’s disk'
    assert_select '#wa-media [data-wa-media-usage] tbody tr', 4
    assert_select "#wa-media-#{@number.id}[data-wa-media-state=idle]"

    assert_enqueued_with(job: WhatsappMediaBackfillJob) do
      post "/settings/whatsapp/numbers/#{@number.id}/save_media", params: { limit: '50', groups: '1' }
    end
    assert_redirected_to "/settings/whatsapp#wa-media-#{@number.id}"
    state = WhatsappMediaBackfill.state(@number.reload)
    assert_equal ['running', 50, true], state.values_at('state', 'limit', 'groups')

    get '/settings/whatsapp'
    assert_select "#wa-media-#{@number.id}[data-wa-media-state=running]"
    assert_select "#wa-media-#{@number.id} button", text: /Pause/

    post "/settings/whatsapp/numbers/#{@number.id}/pause_media"
    assert_equal 'paused', WhatsappMediaBackfill.state(@number.reload)['state']
    get '/settings/whatsapp'
    assert_select "#wa-media-#{@number.id} button", text: /Resume/

    post "/settings/whatsapp/numbers/#{@number.id}/save_media", params: { limit: '9999' }
    assert_nil WhatsappMediaBackfill.state(@number.reload)['limit'], 'only the offered limits'
  end

  test 'without a store the card says it is not set up' do
    ENV['WHATSAPP_MEDIA_STORE'] = 'off'
    get '/settings/whatsapp'
    assert_response :success
    assert_select '#wa-media .crm-badge', text: 'Not set up'
    assert_select '#wa-media form', 0
  end
end
