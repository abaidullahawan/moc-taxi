# frozen_string_literal: true

require 'test_helper'

# The chat dock's stickers (WhatsappStickerSending, WhatsappSticker): the
# company's own set, made from a picture or saved from a chat, and sending one.
#
# The gateway is FakeEvolution. Not transactional, for the same reason as
# WhatsappNumbersTest: User and UserPermission open their own pools.
class WhatsappStickersTest < ActionDispatch::IntegrationTest
  include Devise::Test::IntegrationHelpers

  self.use_transactional_tests = false

  COMPANY = 'test'
  JSON_ACCEPT = { 'Accept' => 'application/json' }.freeze
  CUSTOMER = '923001230001@s.whatsapp.net'
  WEBP = "RIFF\x24\x00\x00\x00WEBPVP8 \x18\x00\x00\x00sticker-one-bytes-padding".b.freeze
  PNG = "\x89PNG\r\n\x1A\n\x00\x00\x00\rIHDR\x00\x00\x02\x00\x00\x00\x02\x00\x08\x06\x00\x00\x00".b.freeze

  setup do
    Thread.current[:ar_connection_key] = :test
    FakeEvolution.start!
    EvolutionApi.forget_instances
    @admin = User.create!(name: 'Wa Admin', email: "wa-st-#{SecureRandom.hex(3)}@example.com",
                          password: 'secret-pass-1', roles: [:super_admin], company_type: 'testing')
    @seller = User.create!(name: 'Wa Seller', email: "wa-st-s-#{SecureRandom.hex(3)}@example.com",
                           password: 'secret-pass-1', roles: [:admin], company_type: 'testing', created_by_id: @admin.id)
    UserPermission.where(user_id: [@admin.id, @seller.id]).update_all(can_accessed: true, is_hidden: false)
    @number = WhatsappNumber.for_company(COMPANY).first
    FakeEvolution.link(@number.instance, phone: '923001112222')
  end

  teardown do
    FakeEvolution.stop!
    conn = ActiveRecord::Base.connection
    written = (conn.tables - %w[schema_migrations ar_internal_metadata]).select do |table|
      conn.select_value("SELECT 1 FROM #{conn.quote_table_name(table)} LIMIT 1")
    end
    conn.disable_referential_integrity do
      written.each { |table| conn.execute("DELETE FROM #{conn.quote_table_name(table)}") }
    end
  end

  def upload(bytes, name = 'sticker.webp')
    file = Rack::Test::UploadedFile.new(StringIO.new(bytes.b), 'image/webp', true, original_filename: name)
    post '/whatsapp-chats/stickers', params: { file: file }, headers: JSON_ACCEPT
    response.parsed_body
  end

  def list
    get '/whatsapp-chats/stickers', headers: JSON_ACCEPT
    response.parsed_body
  end

  def send_it(id, extra = {})
    post '/whatsapp-chats/sticker', params: { sticker_id: id, jid: CUSTOMER }.merge(extra), headers: JSON_ACCEPT, as: :json
    response.parsed_body
  end

  test 'a sticker is added once, listed, served and removed' do
    sign_in @admin

    first = upload(WEBP)['sticker']
    assert_response :success
    assert_equal first, upload(WEBP)['sticker'], 'the same picture is the same sticker'
    second = upload(PNG, 'sticker.png')['sticker']
    assert_equal({ 'stickers' => [second, first], 'can_edit' => true }, list)

    get first['url']
    assert_equal 'image/webp', response.media_type
    assert_equal WEBP, response.body.b

    delete "/whatsapp-chats/stickers/#{first['id']}", headers: JSON_ACCEPT
    assert_equal [second], list['stickers']
    get first['url']
    assert_response :not_found
  end

  test 'only pictures that can be stickers are taken, up to the limits' do
    sign_in @admin

    upload('<svg xmlns="http://www.w3.org/2000/svg"></svg>')
    assert_response :unprocessable_entity
    upload(WEBP + ('x' * WhatsappSticker::MAX_BYTES))
    assert_response :unprocessable_entity
    post '/whatsapp-chats/stickers', headers: JSON_ACCEPT
    assert_response :unprocessable_entity

    now = Time.current
    WhatsappSticker.insert_all!(Array.new(WhatsappSticker::MAX_PER_COMPANY) do |i|
      { company: COMPANY, sha256: i.to_s, content_type: 'image/webp', byte_size: 1, data: 'x', created_at: now, updated_at: now }
    end)
    assert_match(/already have 100/, upload(WEBP)['error'])
  end

  test 'a WebP is sent as it is, a PNG is left for the gateway to convert' do
    sign_in @admin
    webp = upload(WEBP)['sticker']
    png = upload(PNG, 'sticker.png')['sticker']

    reply = send_it(webp['id'], quote: { id: 'THEIRS123', from_me: false, text: 'price?' })
    assert_response :success
    assert_equal CUSTOMER, reply['jid']
    assert reply['id'].present?
    sent = FakeEvolution.stickers_sent.last
    assert_equal Base64.strict_encode64(WEBP), sent['sticker']
    assert_equal true, sent['notConvertSticker']
    assert_equal 'THEIRS123', sent.dig('quoted', 'key', 'id')

    send_it(png['id'])
    assert_response :success
    assert_equal Base64.strict_encode64(PNG), FakeEvolution.stickers_sent.last['sticker']
    assert_not FakeEvolution.stickers_sent.last.key?('notConvertSticker')
  end

  test 'a sticker in a chat is saved to the set' do
    FakeEvolution.media_files['STICKER1'] = { 'base64' => Base64.strict_encode64(WEBP), 'mimetype' => 'image/webp' }
    sign_in @admin

    post '/whatsapp-chats/stickers', params: { message_id: 'STICKER1' }, headers: JSON_ACCEPT, as: :json

    assert_response :success
    assert_equal WEBP, WhatsappSticker.find(response.parsed_body['sticker']['id']).data.b
  end

  test 'another company’s stickers are out of reach' do
    theirs = WhatsappSticker.keep('test_other_company', WEBP)
    sign_in @admin

    assert_empty list['stickers']
    get "/whatsapp-chats/stickers/#{theirs.id}"
    assert_response :not_found
    send_it(theirs.id)
    assert_response :not_found
    delete "/whatsapp-chats/stickers/#{theirs.id}", headers: JSON_ACCEPT
    assert WhatsappSticker.exists?(theirs.id)
    assert_empty FakeEvolution.stickers_sent
  end

  test 'without the whole inbox stickers can be used, but only in one’s own leads’ chats' do
    row = WhatsappSticker.keep(COMPANY, WEBP)
    sign_in @seller

    assert_equal false, list['can_edit']
    assert_equal 1, list['stickers'].size
    upload(PNG)
    assert_response :forbidden
    delete "/whatsapp-chats/stickers/#{row.id}", headers: JSON_ACCEPT
    assert_response :forbidden
    send_it(row.id)
    assert_response :forbidden
    assert_empty FakeEvolution.stickers_sent
  end
end
