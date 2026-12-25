# frozen_string_literal: true

require 'test_helper'
require 'minitest/mock'

# Several WhatsApp numbers per company: Settings → WhatsApp manages them, a
# PDF goes out from the sender's own number, and the chat dock can switch
# between them. The gateway is FakeEvolution, never a real one.
#
# Not transactional, for the same reason as RestaurantScreensTest: User and
# UserPermission open their own pools.
class WhatsappNumbersTest < ActionDispatch::IntegrationTest
  include Devise::Test::IntegrationHelpers

  self.use_transactional_tests = false

  COMPANY = 'test' # the request's connection key (Thread.current[:ar_connection_key])
  HTML = { 'Accept' => 'text/html' }.freeze
  JSON_ACCEPT = { 'Accept' => 'application/json' }.freeze

  setup do
    Thread.current[:ar_connection_key] = :test
    FakeEvolution.start!
    # The gateway's linked numbers are cached for two minutes in SharedCache
    # (Redis), which outlives a test: another test's states leaked in.
    EvolutionApi.forget_instances
    @admin = User.create!(name: 'Wa Admin', email: "wa-admin-#{SecureRandom.hex(3)}@example.com",
                          password: 'secret-pass-1', roles: [:super_admin], company_type: 'testing')
    @seller = User.create!(name: 'Wa Seller', email: "wa-seller-#{SecureRandom.hex(3)}@example.com",
                           password: 'secret-pass-1', roles: [:admin], company_type: 'testing', created_by_id: @admin.id)
    @outsider = User.create!(name: 'Elsewhere', email: "wa-out-#{SecureRandom.hex(3)}@example.com",
                             password: 'secret-pass-1', roles: [:admin], company_type: 'some_other_company')
    UserPermission.where(user_id: [@admin.id, @seller.id]).update_all(can_accessed: true, is_hidden: false)
    @primary = WhatsappNumber.for_company(COMPANY).first
  end

  teardown do
    FakeEvolution.stop!
    WhatsappNumber.where(company: COMPANY).delete_all
    conn = ActiveRecord::Base.connection
    written = (conn.tables - %w[schema_migrations ar_internal_metadata whatsapp_numbers]).select do |table|
      conn.select_value("SELECT 1 FROM #{conn.quote_table_name(table)} LIMIT 1")
    end
    conn.disable_referential_integrity do
      written.each { |table| conn.execute("DELETE FROM #{conn.quote_table_name(table)}") }
    end
  end

  def add_number(label, users: [])
    WhatsappNumber.create!(company: COMPANY, label: label, instance: WhatsappNumber.new_instance_name(COMPANY),
                           user_ids: users)
  end

  test 'the page lists every number with its own state and phone' do
    sales = add_number('Sales', users: [@seller.id])
    FakeEvolution.link(@primary.instance, phone: '923001112222', profile_name: 'Shop')
    sign_in @admin

    get '/settings/whatsapp', headers: HTML

    assert_response :success
    assert_select "#wa-number-#{@primary.id} .crm-card-title", 'Main number'
    assert_select "#wa-number-#{@primary.id} .wa-num-phone", /\+923001112222 · Shop/
    assert_select "#wa-number-#{@primary.id} .crm-badge", 'Default'
    assert_select "#wa-number-#{@primary.id} [data-wa-start]", 0
    assert_select "#wa-number-#{sales.id} .crm-badge--danger", 'Not linked'
    assert_select "#wa-number-#{sales.id} [data-wa-start]", 1
    assert_select "#wa-number-#{sales.id} .wa-num-users", /Used by Wa Seller/
    # One gateway call for the whole list, not one per number.
    assert_equal 1, FakeEvolution.calls.count { |verb, path| verb == :get && path == '/instance/fetchInstances' }
    assert_equal '923001112222', @primary.reload.phone
  end

  test 'adding a number keeps only this company’s users' do
    sign_in @admin

    post '/settings/whatsapp/numbers',
         params: { whatsapp_number: { label: '  Accounts ', user_ids: ['', @seller.id, @outsider.id] } }, headers: HTML

    number = WhatsappNumber.for_company_key(COMPANY).find_by(label: 'Accounts')
    assert number, flash[:alert]
    assert_redirected_to "/settings/whatsapp#wa-number-#{number.id}"
    assert_equal [@seller.id], number.assigned_user_ids
    refute number.is_default?
  end

  test 'unticking everyone clears a number’s users' do
    sales = add_number('Sales', users: [@seller.id])
    sign_in @admin

    patch "/settings/whatsapp/numbers/#{sales.id}", params: { whatsapp_number: { label: 'Sales', user_ids: [''] } },
                                                    headers: HTML

    assert_equal [], sales.reload.assigned_user_ids
  end

  test 'each number pairs under its own instance' do
    sales = add_number('Sales')
    sign_in @admin

    post "/settings/whatsapp/numbers/#{sales.id}/link", headers: JSON_ACCEPT

    assert_response :success
    assert_equal "data:image/png;base64,QR-#{sales.instance}", response.parsed_body['qr']
    assert FakeEvolution.instances.key?(sales.instance)
    refute FakeEvolution.instances.key?(@primary.instance)

    FakeEvolution.link(sales.instance, phone: '923003334444')
    get "/settings/whatsapp/numbers/#{sales.id}/status", headers: JSON_ACCEPT
    assert_equal 'open', response.parsed_body['state']
  end

  # WhatsApp only sends a linked device its recent chats unless the device asks
  # for the full history, and that is read when pairing starts.
  test 'linking asks WhatsApp for the full chat history, also on an instance made before' do
    sales = add_number('Sales')
    # A QR from before still on screen: the instance is kept, settings and all.
    FakeEvolution.instances[sales.instance] = FakeEvolution::Instance.new('connecting', nil, nil)
    FakeEvolution.settings[sales.instance] = EvolutionApi::SETTINGS.merge('rejectCall' => true)
    sign_in @admin

    post "/settings/whatsapp/numbers/#{sales.id}/link", headers: JSON_ACCEPT

    assert_response :success
    assert_equal true, FakeEvolution.settings[sales.instance]['syncFullHistory']
    assert_equal true, FakeEvolution.settings[sales.instance]['rejectCall'], 'its other settings are kept'
    set_at = FakeEvolution.calls.index([:post, "/settings/set/#{sales.instance}"])
    assert set_at < FakeEvolution.calls.index([:get, "/instance/connect/#{sales.instance}"]), 'set before the QR'
    refute FakeEvolution.called?(:delete, "/instance/delete/#{sales.instance}"), 'a QR on screen is not reset'

    # Already on: not set again on the next QR.
    FakeEvolution.calls.clear
    post "/settings/whatsapp/numbers/#{sales.id}/link", headers: JSON_ACCEPT
    refute FakeEvolution.called?(:post, "/settings/set/#{sales.instance}")
  end

  test 'sync chat history relinks the phone, then copies its chats in once it is back' do
    FakeEvolution.link(@primary.instance, phone: '923001112222')
    jid = '923005556666@s.whatsapp.net'
    FakeEvolution.add_message(@primary.instance, jid, text: 'From last month', at: 40.days.ago, push_name: 'Customer')
    sign_in @admin

    get '/settings/whatsapp', headers: HTML
    assert_select "#wa-number-#{@primary.id} form[action$='/sync_history']", 1

    post "/settings/whatsapp/numbers/#{@primary.id}/sync_history", headers: HTML

    assert_redirected_to "/settings/whatsapp?pair=#{@primary.id}#wa-number-#{@primary.id}"
    assert_equal 'close', FakeEvolution.instances[@primary.instance].state, 'unlinked so it can pair again'
    follow_redirect!
    assert_select "#wa-number-#{@primary.id} [data-wa-start]", 1

    # The QR asks for the full history; the phone is scanned.
    post "/settings/whatsapp/numbers/#{@primary.id}/link", headers: JSON_ACCEPT
    assert_equal true, FakeEvolution.settings[@primary.instance]['syncFullHistory']
    FakeEvolution.instances[@primary.instance].state = 'open'

    # Seen linked: the copies are queued once, however often the page polls.
    assert_enqueued_jobs WhatsappHistoryBackfillJob::RUNS_AFTER.size, only: WhatsappHistoryBackfillJob do
      2.times { get "/settings/whatsapp/numbers/#{@primary.id}/status", headers: JSON_ACCEPT }
    end
    assert WhatsappHistoryBackfillJob.copying?(@primary)

    # Both runs read the chat; the second only re-merges the same row.
    FakeEvolution.chats[@primary.instance] << jid
    perform_enqueued_jobs(only: WhatsappHistoryBackfillJob)
    saved = WhatsappMessage.where(instance: @primary.instance, remote_jid: jid)
    assert_equal ['From last month'], saved.pluck(:body)
  ensure
    %i[copying requested].each { |kind| SharedCache.delete(WhatsappHistoryBackfillJob.key(kind, @primary)) } if @primary
    WhatsappMessage.where(company: COMPANY).delete_all
  end

  test 'sync chat history is not offered for an unlinked number' do
    sign_in @admin

    get '/settings/whatsapp', headers: HTML

    assert_select "#wa-number-#{@primary.id} form[action$='/sync_history']", 0
  end

  test 'the last number cannot be removed' do
    sign_in @admin

    delete "/settings/whatsapp/numbers/#{@primary.id}", headers: HTML

    assert_redirected_to '/settings/whatsapp'
    assert WhatsappNumber.exists?(@primary.id)
  end

  test 'removing the default unlinks it on the gateway and promotes the next number' do
    sales = add_number('Sales')
    FakeEvolution.link(@primary.instance, phone: '923001112222')
    sign_in @admin

    delete "/settings/whatsapp/numbers/#{@primary.id}", headers: HTML

    assert_redirected_to '/settings/whatsapp'
    refute WhatsappNumber.exists?(@primary.id)
    assert sales.reload.is_default?
    assert FakeEvolution.called?(:delete, "/instance/logout/#{@primary.instance}")
    refute FakeEvolution.instances.key?(@primary.instance)
  end

  # Evolution answers 400 "instance is not connected" to a logout on a closed
  # instance; that blocked removing every number that was never linked.
  test 'a number whose phone was never linked can be removed' do
    sales = add_number('Sales')
    FakeEvolution.instances[sales.instance] = FakeEvolution::Instance.new('close', nil, nil) # QR shown, never scanned
    sign_in @admin

    delete "/settings/whatsapp/numbers/#{sales.id}", headers: HTML

    assert_redirected_to '/settings/whatsapp'
    assert_nil flash[:alert]
    refute WhatsappNumber.exists?(sales.id)
    refute FakeEvolution.called?(:delete, "/instance/logout/#{sales.instance}")
    refute FakeEvolution.instances.key?(sales.instance)
  end

  test 'a number never created on the gateway can be removed' do
    sales = add_number('Sales')
    sign_in @admin

    delete "/settings/whatsapp/numbers/#{sales.id}", headers: HTML

    assert_nil flash[:alert]
    refute WhatsappNumber.exists?(sales.id)
  end

  test 'unlinking a number that is already unlinked is not an error' do
    FakeEvolution.instances[@primary.instance] = FakeEvolution::Instance.new('close', nil, nil)
    sign_in @admin

    delete "/settings/whatsapp/numbers/#{@primary.id}/unlink", headers: HTML

    assert_redirected_to "/settings/whatsapp#wa-number-#{@primary.id}"
    assert_nil flash[:alert]
    assert_match(/was unlinked/, flash[:notice])
  end

  # Logging out kept the instance with everything Evolution had stored, so a
  # different phone linked next showed the old phone's chats in the dock.
  test 'unlinking clears the phone’s chats, so the next phone linked starts empty' do
    old_jid = '923005556666@s.whatsapp.net'
    FakeEvolution.link(@primary.instance, phone: '923001112222')
    FakeEvolution.chats[@primary.instance] << old_jid
    FakeEvolution.add_message(@primary.instance, old_jid, text: 'Old phone’s chat', at: 1.day.ago)
    sign_in @admin

    get '/whatsapp-chats', headers: JSON_ACCEPT
    assert_equal [old_jid], response.parsed_body['chats'].map { |c| c['jid'] }

    delete "/settings/whatsapp/numbers/#{@primary.id}/unlink", headers: HTML
    assert_match(/was unlinked/, flash[:notice])
    refute FakeEvolution.instances.key?(@primary.instance), 'the instance is dropped, not only logged out'
    assert_empty FakeEvolution.chats[@primary.instance]

    # Show QR code makes the instance again; a new phone scans it.
    post "/settings/whatsapp/numbers/#{@primary.id}/link", headers: JSON_ACCEPT
    assert_response :success
    assert_equal "data:image/png;base64,QR-#{@primary.instance}", response.parsed_body['qr']
    assert_equal true, FakeEvolution.settings[@primary.instance]['syncFullHistory']
    FakeEvolution.link(@primary.instance, phone: '923007778888')

    get '/whatsapp-chats', headers: JSON_ACCEPT
    assert_equal 'open', response.parsed_body['state']
    assert_empty response.parsed_body['chats']
  end

  # Unlinked from the phone itself (Linked devices → Log out), the instance is
  # 'close' with the old chats still on it.
  test 'a number logged out from its phone is cleared before the next phone links' do
    FakeEvolution.instances[@primary.instance] = FakeEvolution::Instance.new('close', nil, nil)
    FakeEvolution.chats[@primary.instance] << '923005556666@s.whatsapp.net'
    sign_in @admin

    post "/settings/whatsapp/numbers/#{@primary.id}/link", headers: JSON_ACCEPT

    assert_response :success
    assert FakeEvolution.called?(:delete, "/instance/delete/#{@primary.instance}")
    assert FakeEvolution.instances.key?(@primary.instance), 'made again for the QR'
    assert_empty FakeEvolution.chats[@primary.instance]
  end

  test 'unlinking forgets the app’s cached lists of that number only' do
    mine = WhatsappChatList.key(@primary.instance)
    sibling = WhatsappChatList.key("#{@primary.instance}-ab12cd")
    WhatsappCache.store.write(mine, { at: Time.now.to_f, chats: [{ 'remoteJid' => 'x' }] })
    WhatsappCache.store.write("whatsapp-lid/#{@primary.instance}/123@lid", '923001112222')
    WhatsappCache.store.write(sibling, { at: Time.now.to_f, chats: [] })
    FakeEvolution.link(@primary.instance, phone: '923001112222')
    sign_in @admin

    delete "/settings/whatsapp/numbers/#{@primary.id}/unlink", headers: HTML

    refute WhatsappCache.store.exist?(mine)
    refute WhatsappCache.store.exist?("whatsapp-lid/#{@primary.instance}/123@lid")
    assert WhatsappCache.store.exist?(sibling), 'another number whose name starts the same is kept'
  ensure
    WhatsappCache.store.delete(sibling) if sibling
  end

  # Evolution drops the old row last, seconds after answering the delete;
  # creating the name before then leaves the new phone's messages unstored.
  test 'pairing again waits for the gateway to drop the old instance' do
    gateway = EvolutionApi.new(@primary.instance)
    lingering = { @primary.instance => { state: 'close' } }
    answers = [lingering, lingering, {}]
    EvolutionApi.stub(:instances, -> { answers.shift || {} }) do
      gateway.stub(:sleep, nil) { gateway.connect(fresh: true) }
    end
    assert_empty answers
    assert FakeEvolution.instances.key?(@primary.instance)

    FakeEvolution.instances.delete(@primary.instance)
    looks = 0
    EvolutionApi.stub(:instances, -> { looks += 1; lingering }) do
      gateway.stub(:sleep, nil) do
        error = assert_raises(EvolutionApi::Error) { gateway.connect(fresh: true) }
        assert_match(/still clearing/, error.message)
      end
    end
    assert_equal EvolutionApi::REMOVAL_CHECKS, looks
    refute FakeEvolution.instances.key?(@primary.instance), 'not created over the old one'
  end

  test 'another company’s number cannot be touched' do
    theirs = WhatsappNumber.create!(company: 'test_other', label: 'Theirs', instance: 'mocpos-test_other')
    sign_in @admin

    delete "/settings/whatsapp/numbers/#{theirs.id}", headers: HTML

    assert WhatsappNumber.exists?(theirs.id)
  ensure
    theirs&.delete
  end

  test 'only admins manage numbers' do
    member = User.create!(name: 'Wa Member', email: "wa-member-#{SecureRandom.hex(3)}@example.com",
                          password: 'secret-pass-1', roles: [:team_member], company_type: 'testing')
    sign_in member

    post '/settings/whatsapp/numbers', params: { whatsapp_number: { label: 'Mine' } }, headers: HTML

    refute WhatsappNumber.for_company_key(COMPANY).exists?(label: 'Mine')
  end

  test 'a PDF goes out from the sender’s assigned number' do
    sales = add_number('Sales', users: [@seller.id])
    FakeEvolution.link(@primary.instance, phone: '923001112222')
    FakeEvolution.link(sales.instance, phone: '923003334444')

    assert_equal sales.instance, deliver_as(@seller)['instance']
    assert_equal @primary.instance, deliver_as(@admin)['instance']
  end

  test 'an assigned number that is not linked is named, not swapped for the default' do
    add_number('Sales', users: [@seller.id])
    FakeEvolution.link(@primary.instance, phone: '923001112222')

    body = deliver_as(@seller, status: :unprocessable_entity)

    assert_match(/“Sales” is not linked/, body['error'])
  end

  test 'the dock switches between numbers for the whole inbox' do
    sales = add_number('Sales')
    FakeEvolution.link(@primary.instance, phone: '923001112222')
    FakeEvolution.link(sales.instance, phone: '923003334444')
    sign_in @admin

    get '/whatsapp-chats', headers: JSON_ACCEPT
    assert_response :success
    assert_equal @primary.id, response.parsed_body.dig('number', 'id')
    assert_equal [[@primary.id, true], [sales.id, true]],
                 response.parsed_body['numbers'].map { |n| [n['id'], n['linked']] }

    get '/whatsapp-chats', params: { wa_number: sales.id }, headers: JSON_ACCEPT
    assert_equal sales.id, response.parsed_body.dig('number', 'id')
    assert FakeEvolution.called?(:post, "/chat/findChats/#{sales.instance}")
  end

  # Evolution keeps a logged-out instance's last owner (ownerJid), so an
  # unlinked number still came back with the phone it used to be.
  test 'the switcher names no phone for a number that is not linked' do
    sales = add_number('Sales')
    sales.update_columns(phone: '923005556666') # remembered from when it was linked
    FakeEvolution.link(@primary.instance, phone: '923001112222')
    FakeEvolution.instances[sales.instance] = FakeEvolution::Instance.new('close', '923005556666', 'Old Phone')
    sign_in @admin

    get '/whatsapp-chats', headers: JSON_ACCEPT

    numbers = response.parsed_body['numbers'].index_by { |n| n['id'] }
    assert_equal ['923001112222', true], numbers[@primary.id].values_at('phone', 'linked')
    assert_equal [nil, false], numbers[sales.id].values_at('phone', 'linked')
  end

  test 'the settings page forgets the phone of a number logged out on the gateway' do
    sales = add_number('Sales')
    sales.update_columns(phone: '923005556666', profile_name: 'Old Phone')
    FakeEvolution.instances[sales.instance] = FakeEvolution::Instance.new('close', '923005556666', 'Old Phone')
    sign_in @admin

    get '/settings/whatsapp', headers: HTML

    assert_response :success
    assert_select "#wa-number-#{sales.id} .wa-num-phone", /No phone linked/
    assert_nil sales.reload.phone
    assert_nil sales.profile_name
  end

  test 'a single-number company gets no switcher' do
    FakeEvolution.link(@primary.instance, phone: '923001112222')
    sign_in @admin

    get '/whatsapp-chats', headers: JSON_ACCEPT

    assert_nil response.parsed_body['numbers']
    refute FakeEvolution.called?(:get, '/instance/fetchInstances')
  end

  private

  # POST /whatsapp-share/sale/1/pdf as user, with the document stubbed: the
  # delivery it creates, or the error body.
  def deliver_as(user, status: :success)
    sign_in user
    share = Struct.new(:phone, :pdf_caption, :pdf_file_name).new('923009998888', 'Invoice', 'invoice.pdf')
    # A stand-in sale: inside the user's history window (HistoryAccess asks
    # a real document within_history?).
    record = Struct.new(:id) { def within_history? = true }.new(1)
    body = nil
    WhatsappShare.stub(:find, record) do
      WhatsappShare.stub(:readable?, true) do
        WhatsappShare.stub(:new, share) do
          post '/whatsapp-share/sale/1/pdf', headers: JSON_ACCEPT
          assert_response status
          body = response.parsed_body
        end
      end
    end
    return body unless body['delivery']

    delivery = WhatsappDelivery.find(body['delivery'])
    FileUtils.rm_f(WhatsappDelivery.path_for(body['delivery']))
    delivery
  ensure
    sign_out user
  end
end
