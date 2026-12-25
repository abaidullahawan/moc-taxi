# frozen_string_literal: true

require 'test_helper'
require 'minitest/mock'

# The R2 bucket and key saved on Developer Tools > Media Storage
# (MediaStorageSettings), how WhatsappMediaStore picks them over the R2_*
# environment, and its connection test against a stubbed S3 client.
class MediaStorageSettingsTest < ActiveSupport::TestCase
  ACCOUNT = 'a1b2c3d4e5f60718293a4b5c6d7e8f90'
  ENV_KEYS = %w[R2_ACCOUNT_ID R2_ENDPOINT R2_ACCESS_KEY_ID R2_SECRET_ACCESS_KEY R2_BUCKET].freeze

  setup do
    @saved_env = ENV.to_h.slice(*ENV_KEYS)
    ENV_KEYS.each { |k| ENV.delete(k) }
    MediaStorageSettings.clear!
  end

  teardown do
    MediaStorageSettings.clear!
    ENV_KEYS.each { |k| ENV.delete(k) }
    @saved_env.each { |k, v| ENV[k] = v }
  end

  def save(**changes)
    MediaStorageSettings.update!(**{ account_id: ACCOUNT, bucket: 'munshi-whatsapp-media',
                                     access_key_id: 'abcdef0123456789abcdef0123456789',
                                     secret_access_key: 'secret-0123456789' }.merge(changes))
  end

  test 'saved, the secret is encrypted in Redis and read back; a blank secret keeps it' do
    save
    raw = Sidekiq.redis { |r| r.hget(MediaStorageSettings.key, 'secret_access_key') }
    assert_not_includes raw, 'secret-0123456789'

    MediaStorageSettings.reload!
    current = MediaStorageSettings.settings
    assert_equal 'secret-0123456789', current[:secret_access_key]
    assert_equal ACCOUNT, current[:account_id]
    assert MediaStorageSettings.configured?

    save(bucket: 'other-bucket', secret_access_key: '')
    assert_equal 'secret-0123456789', MediaStorageSettings.settings[:secret_access_key]
    assert_equal 'other-bucket', MediaStorageSettings.settings[:bucket]
  end

  test 'the bucket’s S3 address pasted as the account finds the account, bucket and jurisdiction' do
    save(account_id: " https://#{ACCOUNT.upcase}.r2.cloudflarestorage.com/munshi-whatsapp-media ", bucket: '')
    current = MediaStorageSettings.settings
    assert_equal ACCOUNT, current[:account_id]
    assert_equal 'munshi-whatsapp-media', current[:bucket]
    assert_nil current[:endpoint]

    save(account_id: "https://#{ACCOUNT}.eu.r2.cloudflarestorage.com", bucket: 'eu-bucket')
    assert_equal "https://#{ACCOUNT}.eu.r2.cloudflarestorage.com", MediaStorageSettings.settings[:endpoint]
    assert_equal "https://#{ACCOUNT}.eu.r2.cloudflarestorage.com", WhatsappMediaStore.endpoint
  end

  test 'wrong values are refused with a sentence that says which' do
    assert_raises(ArgumentError, /account ID/) { save(account_id: 'not-an-account') }
    assert_raises(ArgumentError, /bucket name/) { save(bucket: 'Has Spaces') }
    assert_raises(ArgumentError, /Access Key ID/) { save(access_key_id: 'token value: x-y') }
    assert_not MediaStorageSettings.configured?, 'nothing half-saved'
  end

  test 'a complete key on the page wins over the environment, which is used until then' do
    ENV.update('R2_ACCOUNT_ID' => 'f' * 32, 'R2_ACCESS_KEY_ID' => 'envkey', 'R2_SECRET_ACCESS_KEY' => 'envsecret', 'R2_BUCKET' => 'env-bucket')
    assert_equal :env, WhatsappMediaStore.r2[:source]
    assert_equal 'env-bucket', WhatsappMediaStore.bucket

    save(secret_access_key: '') # no secret yet: incomplete
    assert_equal :env, WhatsappMediaStore.r2[:source]

    save
    config = WhatsappMediaStore.r2
    assert_equal :page, config[:source]
    assert_equal 'munshi-whatsapp-media', config[:bucket]
    assert_equal "https://#{ACCOUNT}.r2.cloudflarestorage.com", config[:endpoint]
    assert WhatsappMediaStore.r2_configured?

    MediaStorageSettings.clear!
    assert_equal :env, WhatsappMediaStore.r2[:source]
  end

  def stubbed_s3
    require 'aws-sdk-s3'
    Aws::S3::Client.new(stub_responses: true, region: 'auto', access_key_id: 'x', secret_access_key: 'y')
  end

  test 'the connection test writes, reads back and deletes one file' do
    save
    client = stubbed_s3
    written = {}
    client.stub_responses(:put_object, lambda { |ctx|
      written[ctx.params[:key]] = ctx.params[:body]
      {}
    })
    client.stub_responses(:get_object, ->(ctx) { { body: written.fetch(ctx.params[:key]) } })
    deleted = []
    client.stub_responses(:delete_object, ->(ctx) { deleted << ctx.params[:key] and {} })

    WhatsappMediaStore.stub(:s3, client) { assert WhatsappMediaStore.test! }
    assert_equal 1, written.size
    assert_match %r{\Awhatsapp/_connection-test/}, written.keys.first
    assert_equal written.keys, deleted
  end

  test 'a failed test says what to fix' do
    save
    cases = {
      'AccessDenied' => /can’t write to “munshi-whatsapp-media”.*Object Read & Write/,
      'InvalidAccessKeyId' => /access key ID or the secret is wrong/,
      'SignatureDoesNotMatch' => /access key ID or the secret is wrong/,
      'NoSuchBucket' => /no bucket named “munshi-whatsapp-media”/
    }
    cases.each do |code, message|
      client = stubbed_s3
      client.stub_responses(:put_object, code)
      error = WhatsappMediaStore.stub(:s3, client) { assert_raises(WhatsappMediaStore::Error) { WhatsappMediaStore.test! } }
      assert_match message, error.message, code
    end

    client = stubbed_s3
    client.stub_responses(:get_object, 'AccessDenied')
    error = WhatsappMediaStore.stub(:s3, client) { assert_raises(WhatsappMediaStore::Error) { WhatsappMediaStore.test! } }
    assert_match(/can’t read back/, error.message)
  end

  test 'not set up, the test says so without calling Cloudflare' do
    error = assert_raises(WhatsappMediaStore::Error) { WhatsappMediaStore.test! }
    assert_match(/not set up/, error.message)
  end
end
