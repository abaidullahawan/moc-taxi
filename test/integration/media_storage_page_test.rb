# frozen_string_literal: true

require 'test_helper'
require 'minitest/mock'

# Developer Tools > Media Storage (pos_settings#media_storage): developers
# enter the R2 bucket and key, save and test them; nobody else opens it.
# WhatsappMediaStore.test! is stubbed: no Cloudflare. Not transactional, as
# RestaurantScreensTest (User opens its own pool).
class MediaStoragePageTest < ActionDispatch::IntegrationTest
  include Devise::Test::IntegrationHelpers

  self.use_transactional_tests = false

  ACCOUNT = 'a1b2c3d4e5f60718293a4b5c6d7e8f90'
  FORM = { account_id: ACCOUNT, bucket: 'munshi-whatsapp-media',
           access_key_id: 'abcdef0123456789abcdef0123456789', secret_access_key: 'the-secret-value' }.freeze

  setup do
    Thread.current[:ar_connection_key] = :test
    MediaStorageSettings.clear!
    @user = User.create!(name: 'Dev', email: "dev-#{SecureRandom.hex(3)}@example.com",
                         password: 'secret-pass-1', roles: [:developer])
    sign_in @user
  end

  teardown do
    MediaStorageSettings.clear!
    conn = ActiveRecord::Base.connection
    written = (conn.tables - %w[schema_migrations ar_internal_metadata]).select do |table|
      conn.select_value("SELECT 1 FROM #{conn.quote_table_name(table)} LIMIT 1")
    end
    conn.disable_referential_integrity do
      written.each { |table| conn.execute("DELETE FROM #{conn.quote_table_name(table)}") }
    end
  end

  def html_get(path)
    get path, headers: { 'Accept' => 'text/html' }
  end

  test 'a developer saves the key and tests it in one click' do
    html_get media_storage_pos_settings_path
    assert_response :success
    assert_includes response.body, 'Cloudflare R2'
    assert_includes response.body, 'Create Account API token'

    called = 0
    WhatsappMediaStore.stub(:test!, -> { called += 1 }) do
      patch update_media_storage_pos_settings_path, params: FORM.merge(test: '1')
    end
    assert_equal 1, called
    assert_redirected_to media_storage_pos_settings_path
    assert_match(/Connected/, flash[:notice])
    assert_equal 'the-secret-value', MediaStorageSettings.settings[:secret_access_key]

    html_get media_storage_pos_settings_path
    assert_includes response.body, 'Passed'
    assert_not_includes response.body, 'the-secret-value', 'the secret is never shown back'
    assert_includes response.body, 'Saved. Leave empty to keep it'
  end

  test 'a failed test is shown on the page and kept until the key changes' do
    patch update_media_storage_pos_settings_path, params: FORM
    assert_match(/Saved/, flash[:notice])

    failing = -> { raise WhatsappMediaStore::Error, 'The key can’t write to “munshi-whatsapp-media”.' }
    WhatsappMediaStore.stub(:test!, failing) { post test_media_storage_pos_settings_path }
    assert_match(/Connection failed\. The key can’t write/, flash[:alert])

    html_get media_storage_pos_settings_path
    assert_includes response.body, 'Last test failed: The key can’t write'

    patch update_media_storage_pos_settings_path, params: FORM.merge(secret_access_key: '')
    html_get media_storage_pos_settings_path
    assert_not_includes response.body, 'Last test failed'
  end

  test 'a wrong value is refused and nothing is saved' do
    patch update_media_storage_pos_settings_path, params: FORM.merge(access_key_id: 'paste of the token value!')
    assert_match(/Access Key ID/, flash[:alert])
    assert_not MediaStorageSettings.configured?
  end

  test 'removing the key forgets it' do
    patch update_media_storage_pos_settings_path, params: FORM
    post clear_media_storage_pos_settings_path
    assert_not MediaStorageSettings.configured?
  end

  test 'nobody but a developer opens or changes it' do
    @user.update!(roles: [:super_admin])
    html_get media_storage_pos_settings_path
    assert_redirected_to root_path
    patch update_media_storage_pos_settings_path, params: FORM
    assert_redirected_to root_path
    assert_not MediaStorageSettings.configured?
  end
end
