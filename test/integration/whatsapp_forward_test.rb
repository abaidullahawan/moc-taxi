# frozen_string_literal: true

require 'test_helper'
require 'minitest/mock'

# Forwarding a message from the dock to another chat of the same number
# (WhatsappChatsController#forward): a text is sent as text; a file is
# downloaded from WhatsApp and sent again with its caption. The gateway is
# FakeEvolution. Not transactional, as WhatsappEditDeleteSearchTest.
class WhatsappForwardTest < ActionDispatch::IntegrationTest
  include Devise::Test::IntegrationHelpers

  self.use_transactional_tests = false

  COMPANY = 'test'
  JSON_HEADERS = { 'Accept' => 'application/json', 'Content-Type' => 'application/json' }.freeze

  setup do
    Thread.current[:ar_connection_key] = :test
    FakeEvolution.start!
    EvolutionApi.forget_instances
    @admin = User.create!(name: 'Wa Admin', email: "wa-fwd-#{SecureRandom.hex(3)}@example.com",
                          password: 'secret-pass-1', roles: [:super_admin], company_type: 'testing')
    UserPermission.where(user_id: @admin.id).update_all(can_accessed: true, is_hidden: false)
    @number = WhatsappNumber.for_company(COMPANY).first
    FakeEvolution.link(@number.instance, phone: '923001112222')
    @to = "92300#{rand(1_000_000..9_999_999)}@s.whatsapp.net"
    sign_in @admin
  end

  teardown do
    FakeEvolution.stop!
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

  def forward(**body)
    post '/whatsapp-chats/forward', params: { jid: @to, id: 'MSGFWD000001' }.merge(body).to_json, headers: JSON_HEADERS
  end

  def file(mime, name = nil, bytes = 'file-bytes')
    FakeEvolution.media_files['MSGFWD000001'] = { 'base64' => Base64.strict_encode64(bytes), 'mimetype' => mime,
                                                   'fileName' => name }.compact
  end

  test 'a text goes out as text to the chosen chat, and is kept as sent by the user' do
    forward(text: 'Plot 12 is still available')
    assert_response :success
    sent = FakeEvolution.sent_texts.last
    assert_equal @to, sent['number']
    assert_equal 'Plot 12 is still available', sent['text']
    assert_equal @to, response.parsed_body['jid']
    assert_equal @admin.id, WhatsappMessage.find_by(message_id: response.parsed_body['id'])&.sent_by_user_id
  end

  test 'a photo is downloaded and sent again with its caption only' do
    file('image/jpeg; charset=binary', 'IMG-1.jpg')
    forward(kind: 'image', text: '📷 Front elevation')
    assert_response :success
    sent = FakeEvolution.media_sent.last
    assert_equal 'image', sent['mediatype']
    assert_equal 'image/jpeg', sent['mimetype']
    assert_equal 'Front elevation', sent['caption']
    assert_equal Base64.strict_encode64('file-bytes'), sent['media']
    assert_empty FakeEvolution.sent_texts

    file('image/jpeg')
    forward(kind: 'image', text: '📷 Photo')
    assert_nil FakeEvolution.media_sent.last['caption'], 'no caption for a bare photo'
    assert_equal 'photo.jpg', FakeEvolution.media_sent.last['fileName']
  end

  test "a document keeps its name, and its caption is what follows the name" do
    file('application/pdf', 'Payment plan.pdf')
    forward(kind: 'document', text: '📄 Payment plan.pdf Please check page 2')
    assert_response :success
    sent = FakeEvolution.media_sent.last
    assert_equal %w[document Payment\ plan.pdf Please\ check\ page\ 2], sent.values_at('mediatype', 'fileName', 'caption')
  end

  test 'a video goes as a video, a voice note as a voice note, a sticker as a sticker' do
    file('video/mp4', nil)
    forward(kind: 'video', text: '🎥 Video')
    assert_equal %w[video video.mp4], FakeEvolution.media_sent.last.values_at('mediatype', 'fileName')

    file('audio/ogg; codecs=opus')
    WhatsappVoice.stub(:available?, false) { forward(kind: 'audio', text: '🎤 Voice message') }
    assert_response :success
    assert_equal Base64.strict_encode64('file-bytes'), FakeEvolution.voice_notes.last['audio']

    file('image/webp')
    forward(kind: 'sticker', text: 'Sticker')
    assert_response :success
    assert_equal Base64.strict_encode64('file-bytes'), FakeEvolution.stickers_sent.last['sticker']
  end

  test 'a file WhatsApp no longer has is not sent, and says why' do
    forward(kind: 'image', text: '📷 Photo')
    assert_response :bad_gateway
    assert_match(/no longer on WhatsApp/, response.parsed_body['error'])
    assert_empty FakeEvolution.media_sent
  end

  test 'a file over the limit is not sent' do
    file('application/pdf', 'big.pdf', 'x' * (WhatsappChatsController::MAX_FILE + 1))
    forward(kind: 'document', text: '📄 big.pdf')
    assert_response :unprocessable_entity
    assert_empty FakeEvolution.media_sent
  end

  test 'a location, an empty text or a bad id is refused' do
    forward(kind: 'location', text: '📍 Office')
    assert_response :unprocessable_entity
    forward(text: '  ')
    assert_response :unprocessable_entity
    forward(id: 'x', text: 'hi')
    assert_response :unprocessable_entity
    assert_empty FakeEvolution.sent_texts
  end

  test 'a number typed in is checked on WhatsApp first' do
    FakeEvolution.off_whatsapp << '923009998877'
    post '/whatsapp-chats/forward', params: { number: '0300 9998877', id: 'MSGFWD000001', text: 'hi' }.to_json,
                                    headers: JSON_HEADERS
    assert_response :unprocessable_entity
    assert_empty FakeEvolution.sent_texts
  end

  test 'only the whole inbox can forward' do
    user = User.create!(name: 'Wa Agent', email: "wa-fwd-agent-#{SecureRandom.hex(3)}@example.com",
                        password: 'secret-pass-1', roles: [:salesman], company_type: 'testing')
    UserPermission.where(user_id: user.id).update_all(can_accessed: true, is_hidden: false)
    sign_in user
    forward(text: 'hi')
    assert_response :forbidden
    assert_empty FakeEvolution.sent_texts
  end
end
