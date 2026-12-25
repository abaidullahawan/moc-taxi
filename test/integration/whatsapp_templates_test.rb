# frozen_string_literal: true

require 'test_helper'

# WhatsApp reply templates (WhatsappTemplate): Settings → WhatsApp manages them
# (WhatsappTemplatesController) and the chat dock reads them
# (WhatsappChatsController#templates). The gateway is FakeEvolution.
#
# Not transactional, for the same reason as WhatsappNumbersTest: User and
# UserPermission open their own pools.
class WhatsappTemplatesTest < ActionDispatch::IntegrationTest
  include Devise::Test::IntegrationHelpers

  self.use_transactional_tests = false

  COMPANY = 'test'
  HTML = { 'Accept' => 'text/html' }.freeze
  JSON_ACCEPT = { 'Accept' => 'application/json' }.freeze

  setup do
    Thread.current[:ar_connection_key] = :test
    FakeEvolution.start!
    @admin = User.create!(name: 'Wa Admin', email: "wa-admin-#{SecureRandom.hex(3)}@example.com",
                          password: 'secret-pass-1', roles: [:super_admin], company_type: 'testing')
    UserPermission.where(user_id: @admin.id).update_all(can_accessed: true, is_hidden: false)
  end

  teardown do
    FakeEvolution.stop!
    WhatsappTemplate.where(company: [COMPANY, 'elsewhere']).delete_all
    WhatsappNumber.where(company: COMPANY).delete_all
    conn = ActiveRecord::Base.connection
    written = (conn.tables - %w[schema_migrations ar_internal_metadata whatsapp_numbers]).select do |table|
      conn.select_value("SELECT 1 FROM #{conn.quote_table_name(table)} LIMIT 1")
    end
    conn.disable_referential_integrity do
      written.each { |table| conn.execute("DELETE FROM #{conn.quote_table_name(table)}") }
    end
  end

  test 'an admin adds, edits and deletes a template, emoji included' do
    sign_in @admin

    post '/settings/whatsapp/templates', params: { whatsapp_template: { title: '  Price  list ', body: "Hi {name} 👋\r\nOur prices:" } },
                                         headers: HTML
    template = WhatsappTemplate.for_company(COMPANY).sole
    assert_equal 'Price list', template.title
    assert_equal "Hi {name} 👋\nOur prices:", template.body
    assert_equal @admin.id, template.created_by_id

    patch "/settings/whatsapp/templates/#{template.id}", params: { whatsapp_template: { title: 'Prices', body: 'New text' } }, headers: HTML
    template.reload
    assert_equal ['Prices', 'New text'], [template.title, template.body]

    delete "/settings/whatsapp/templates/#{template.id}", headers: HTML
    refute WhatsappTemplate.exists?(template.id)
  end

  test 'titles are unique per company, ignoring case' do
    WhatsappTemplate.create!(company: COMPANY, title: 'Greeting', body: 'Hi')
    sign_in @admin

    post '/settings/whatsapp/templates', params: { whatsapp_template: { title: 'greeting', body: 'Hello' } }, headers: HTML

    assert_equal 1, WhatsappTemplate.for_company(COMPANY).count
    assert_match(/already used/, flash[:alert])
    assert WhatsappTemplate.create(company: 'elsewhere', title: 'Greeting', body: 'Hi').persisted?
  end

  test 'starter templates are added once, around the ones already there' do
    WhatsappTemplate.create!(company: COMPANY, title: 'Greeting', body: 'Our own greeting')
    sign_in @admin

    post '/settings/whatsapp/templates/starters', headers: HTML
    post '/settings/whatsapp/templates/starters', headers: HTML

    titles = WhatsappTemplate.for_company(COMPANY).pluck(:title)
    assert_equal WhatsappTemplate::STARTERS.size, titles.size
    assert_equal 'Our own greeting', WhatsappTemplate.find_by(company: COMPANY, title: 'Greeting').body
  end

  test 'the settings page shows the templates card' do
    WhatsappTemplate.create!(company: COMPANY, title: 'Follow-up', body: 'Any questions, {name}?')
    sign_in @admin

    get '/settings/whatsapp', headers: HTML

    assert_response :success
    assert_select '#wa-templates .wa-tpl-row strong', 'Follow-up'
    assert_select '#wa-templates form[action=?]', '/settings/whatsapp/templates/starters'
  end

  test 'the dock lists the company’s own templates, to any user, and only admins get the manage link' do
    WhatsappTemplate.create!(company: COMPANY, title: 'B thanks', body: 'Thank you!')
    WhatsappTemplate.create!(company: COMPANY, title: 'A hello', body: 'Hello {name}')
    WhatsappTemplate.create!(company: 'elsewhere', title: 'Not ours', body: 'x')
    sign_in @admin

    get '/whatsapp-chats/templates', headers: JSON_ACCEPT

    assert_response :success
    data = response.parsed_body
    assert_equal ['A hello', 'B thanks'], data['templates'].map { |t| t['title'] }
    assert_equal 'Wa Admin', data['me']
    assert_equal '/settings/whatsapp#wa-templates', data['manage_url']

    member = User.create!(name: 'Wa Member', email: "wa-member-#{SecureRandom.hex(3)}@example.com",
                          password: 'secret-pass-1', roles: [:team_member], company_type: 'testing')
    sign_in member
    get '/whatsapp-chats/templates', headers: JSON_ACCEPT

    assert_response :success
    assert_equal 2, response.parsed_body['templates'].size
    assert_nil response.parsed_body['manage_url']
  end

  test 'only admins manage templates' do
    member = User.create!(name: 'Wa Member', email: "wa-member-#{SecureRandom.hex(3)}@example.com",
                          password: 'secret-pass-1', roles: [:team_member], company_type: 'testing')
    sign_in member

    post '/settings/whatsapp/templates', params: { whatsapp_template: { title: 'Mine', body: 'x' } }, headers: HTML
    post '/settings/whatsapp/templates/starters', headers: HTML

    assert_equal 0, WhatsappTemplate.for_company(COMPANY).count
  end

  # ── a photo or PDF on a template ────────────────────────────────────────
  PNG = Base64.decode64('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==')
  PDF = "%PDF-1.4\n1 0 obj<</Type/Catalog>>endobj\ntrailer<</Root 1 0 R>>\n%%EOF\n"

  def upload(bytes, name, type)
    file = Tempfile.new(['tpl', File.extname(name)])
    file.binmode
    file.write(bytes)
    file.rewind
    Rack::Test::UploadedFile.new(file, type, true, original_filename: name)
  end

  test 'a template can carry a photo and no text; the dock gets it and any user can fetch it' do
    sign_in @admin
    post '/settings/whatsapp/templates',
         params: { whatsapp_template: { title: 'Location map', body: '', media: upload(PNG, 'map.png', 'image/png') } },
         headers: HTML
    assert_redirected_to '/settings/whatsapp#wa-templates'
    template = WhatsappTemplate.find_by!(company: COMPANY, title: 'Location map')
    assert_equal ['image/png', 'map.png', PNG.bytesize], [template.media_type, template.media_name, template.media_size]

    member = User.create!(name: 'Wa Member', email: "wa-member-#{SecureRandom.hex(3)}@example.com",
                          password: 'secret-pass-1', roles: [:team_member], company_type: 'testing')
    sign_in member
    get '/whatsapp-chats/templates', headers: JSON_ACCEPT
    media = response.parsed_body['templates'].sole['media']
    assert_equal ['map.png', 'image/png', true], media.values_at('name', 'type', 'image')
    assert_match %r{\A/settings/whatsapp/templates/#{template.id}/media\?v=\d+\z}, media['url']

    get media['url']
    assert_response :success
    assert_equal 'image/png', response.media_type
    assert_equal PNG, response.body.b
  end

  test 'the file kind is read from its bytes, and size is capped' do
    sign_in @admin
    post '/settings/whatsapp/templates',
         params: { whatsapp_template: { title: 'Fake', body: 'x', media: upload('<html>hi</html>', 'photo.jpg', 'image/jpeg') } },
         headers: HTML
    assert_match(/Attachment must be a photo/, flash[:alert])

    big = PNG + ("\0" * WhatsappTemplate::MAX_MEDIA) # still a PNG by its bytes
    post '/settings/whatsapp/templates',
         params: { whatsapp_template: { title: 'Big', body: 'x', media: upload(big, 'big.png', 'image/png') } }, headers: HTML
    assert_match(/Attachment can be at most/, flash[:alert])
    assert_equal 0, WhatsappTemplate.where(company: COMPANY).count
  end

  test 'editing replaces or removes the file, and an empty template is refused' do
    template = WhatsappTemplate.new(company: COMPANY, title: 'Brochure', body: 'Our brochure, {name}')
    template.attach_media(upload(PNG, 'cover.png', 'image/png'))
    template.save!
    sign_in @admin

    patch "/settings/whatsapp/templates/#{template.id}",
          params: { whatsapp_template: { title: 'Brochure', body: 'Our brochure', media: upload(PDF, 'brochure.pdf', 'application/pdf') } },
          headers: HTML
    assert_equal ['application/pdf', 'brochure.pdf'], template.reload.values_at(:media_type, :media_name)

    patch "/settings/whatsapp/templates/#{template.id}",
          params: { whatsapp_template: { title: 'Brochure', body: '', remove_media: '1' } }, headers: HTML
    assert_match(/needs text or an attachment/, flash[:alert])
    assert template.reload.media?, 'nothing saved'

    patch "/settings/whatsapp/templates/#{template.id}",
          params: { whatsapp_template: { title: 'Brochure', body: 'Ask us for the brochure', remove_media: '1' } }, headers: HTML
    template.reload
    refute template.media?
    assert_nil template.media_data

    get '/settings/whatsapp', headers: HTML
    assert_select "#wa-template-edit-#{template.id} input[type=file][name='whatsapp_template[media]']"
    assert_select "#wa-template-edit-#{template.id} form[enctype='multipart/form-data']"
  end

  test 'another company’s template file is not served, and lists never load files' do
    theirs = WhatsappTemplate.new(company: 'elsewhere', title: 'Theirs', body: 'x')
    theirs.attach_media(upload(PNG, 'x.png', 'image/png'))
    theirs.save!
    sign_in @admin

    get "/settings/whatsapp/templates/#{theirs.id}/media"
    assert_response :not_found

    listed = WhatsappTemplate.for_company('elsewhere').listed.sole
    assert listed.media?
    refute listed.has_attribute?(:media_data)
  end
end
