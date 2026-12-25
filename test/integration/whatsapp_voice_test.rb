# frozen_string_literal: true

require 'test_helper'
require 'minitest/mock'
require 'open3'

# Voice messages from the dock (WhatsappChatsController#voice, 2026-12-10):
# the browser's recording (WebM / Ogg / MP4) is turned into an Ogg Opus voice
# note (WhatsappVoice) and sent through Evolution's sendWhatsAppAudio, named
# after the team member who recorded it.
#
# The gateway is FakeEvolution. The recordings are made with the local ffmpeg,
# so those tests skip where it has no Opus encoder.
class WhatsappVoiceTest < ActionDispatch::IntegrationTest
  include Devise::Test::IntegrationHelpers

  self.use_transactional_tests = false

  COMPANY = 'test'
  JSON_ACCEPT = { 'Accept' => 'application/json' }.freeze
  PNG = Base64.decode64('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==')

  setup do
    Thread.current[:ar_connection_key] = :test
    FakeEvolution.start!
    EvolutionApi.forget_instances
    @admin = User.create!(name: 'Wa Voice', email: "wa-voice-#{SecureRandom.hex(3)}@example.com",
                          password: 'secret-pass-1', roles: [:super_admin], company_type: 'testing')
    UserPermission.where(user_id: @admin.id).update_all(can_accessed: true, is_hidden: false)
    @primary = WhatsappNumber.for_company(COMPANY).first
    FakeEvolution.link(@primary.instance, phone: '923001112222')
    @jid = "92300#{rand(1_000_000..9_999_999)}@s.whatsapp.net"
  end

  teardown do
    FakeEvolution.stop!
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

  # A second of tone, as a browser's MediaRecorder would make it.
  # Safari's MP4 is fragmented (extra), which is also what lets it go to a pipe.
  def recording(format, codec, *extra)
    out, status = Open3.capture2('ffmpeg', '-hide_banner', '-loglevel', 'error', '-f', 'lavfi',
                                 '-i', 'sine=frequency=440:duration=1', '-c:a', codec, *extra, '-f', format, 'pipe:1',
                                 binmode: true)
    skip "ffmpeg could not make a #{format} recording" unless status.success? && out.bytesize.positive?
    out
  end

  def upload(data, name, type)
    file = Tempfile.new(['voice', File.extname(name)], binmode: true)
    file.write(data)
    file.rewind
    Rack::Test::UploadedFile.new(file, type, true, original_filename: name)
  end

  def post_voice(data, name: 'voice.webm', type: 'audio/webm')
    post '/whatsapp-chats/voice', params: { jid: @jid, file: upload(data, name, type) }, headers: JSON_ACCEPT
  end

  test 'a WebM recording goes out as an Ogg Opus voice note, named after its sender' do
    skip 'no ffmpeg with Opus here' unless WhatsappVoice.available?
    sign_in @admin

    post_voice(recording('webm', 'libopus'))

    assert_response :success
    body = response.parsed_body
    assert_equal 'Wa Voice', body['sent_by']
    assert_equal @jid, body['jid']

    sent = FakeEvolution.voice_notes.last
    assert_equal @jid, sent['number']
    assert_equal true, sent['encoding']
    assert_equal 'OggS', Base64.decode64(sent['audio'])[0, 4], 'converted to Ogg before it is sent'

    stored = WhatsappMessage.find_by(instance: @primary.instance, message_id: body['id'])
    assert_equal @admin.id, stored&.sent_by_user_id

    get '/whatsapp-chats/messages', params: { jid: @jid }, headers: JSON_ACCEPT
    voice = response.parsed_body['messages'].find { |m| m['id'] == body['id'] }
    assert_equal ['audio', '🎤 Voice message', 'Wa Voice'], voice.values_at('kind', 'text', 'sent_by')
  end

  test "Safari's MP4 recording is converted too" do
    skip 'no ffmpeg with Opus here' unless WhatsappVoice.available?
    sign_in @admin

    post_voice(recording('mp4', 'aac', '-movflags', 'frag_keyframe+empty_moov'), name: 'voice.mp4', type: 'audio/mp4')

    assert_response :success
    assert_equal 'OggS', Base64.decode64(FakeEvolution.voice_notes.last['audio'])[0, 4]
  end

  test 'a file that is not audio is refused before the gateway' do
    sign_in @admin

    post_voice(PNG, name: 'voice.webm', type: 'audio/webm')

    assert_response :unprocessable_entity
    assert_match(/not audio/, response.parsed_body['error'])
    assert_empty FakeEvolution.voice_notes
  end

  test 'a broken recording is refused with a reason, not a gateway error' do
    skip 'no ffmpeg with Opus here' unless WhatsappVoice.available?
    sign_in @admin

    # A WebM header and nothing after it.
    post_voice("\x1A\x45\xDF\xA3".b + ("\0" * 64))

    assert_response :unprocessable_entity
    assert_match(/could not be read as audio/, response.parsed_body['error'])
    assert_empty FakeEvolution.voice_notes
  end

  test 'nothing attached is refused' do
    sign_in @admin

    post '/whatsapp-chats/voice', params: { jid: @jid }, headers: JSON_ACCEPT

    assert_response :unprocessable_entity
    assert_empty FakeEvolution.voice_notes
  end

  test 'without ffmpeg the recording goes to Evolution as it is, which converts it' do
    sign_in @admin
    data = "OggS".b + ("\0" * 200)

    WhatsappVoice.stub(:available?, false) do
      post_voice(data, name: 'voice.ogg', type: 'audio/ogg')
    end

    assert_response :success
    assert_equal data, Base64.decode64(FakeEvolution.voice_notes.last['audio'])
  end
end
