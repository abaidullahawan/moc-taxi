# frozen_string_literal: true

require 'test_helper'
require 'open3'

# Saved WhatsApp media (WhatsappMediaFile): one copy per content, photos made
# smaller, each kind kept for its time, and the nightly prune deleting an
# object only once no message points at it. The store is this test's own
# folder (WhatsappMediaStore on disk).
class WhatsappMediaFileTest < ActiveSupport::TestCase
  COMPANY = 'test'

  setup do
    @saved_env = ENV.to_h.slice('WHATSAPP_MEDIA_STORE', 'WHATSAPP_MEDIA_MAX_MB', 'WHATSAPP_MEDIA_KEEP_DAYS')
    ENV['WHATSAPP_MEDIA_STORE'] = 'disk'
    @dir = Dir.mktmpdir('wa-media')
    WhatsappMediaStore.root = @dir
    @number = WhatsappNumber.for_company(COMPANY).first
  end

  teardown do
    %w[WHATSAPP_MEDIA_STORE WHATSAPP_MEDIA_MAX_MB WHATSAPP_MEDIA_KEEP_DAYS].each { |k| ENV.delete(k) }
    @saved_env.each { |k, v| ENV[k] = v }
    WhatsappMediaStore.root = nil
    FileUtils.rm_rf(@dir)
  end

  def objects
    Dir.glob(File.join(@dir, 'whatsapp', '*', '*'))
  end

  def keep(id, data, **opts)
    WhatsappMediaFile.keep!(@number, id, data, mime: opts.delete(:mime) || 'application/pdf', **opts)
  end

  # A photo straight from a camera: big, and saved at high quality.
  def camera_photo(format = 'jpg', alpha: false)
    args = ['convert', '-size', '2400x1600', 'plasma:fractal', '-seed', '7']
    args += ['-alpha', 'set', '-channel', 'A', '-evaluate', 'set', '50%'] if alpha
    out, status = Open3.capture2(*args, '-quality', '97', "#{format}:-", binmode: true)
    skip 'ImageMagick is not installed' unless status.success?
    out
  end

  test 'a file sent to several chats is stored once, and every message points at it' do
    pdf = "%PDF-1.4 price list #{SecureRandom.hex(20)}"
    a = keep('MSGA00000001', pdf, name: 'Price list.pdf', chat_jid: '923001111111@s.whatsapp.net')
    b = keep('MSGB00000002', pdf, name: 'prices.pdf')

    assert_equal %w[stored stored], [a.status, b.status]
    assert_equal a.sha256, b.sha256
    assert_equal 1, objects.size
    assert_equal pdf, b.read
    assert_equal 'document', a.kind
    assert_nil a.expires_at, 'documents are kept for good'
    assert_equal 'prices.pdf', b.file_name
    assert_equal a.id, keep('MSGA00000001', 'other bytes').id, 'a message already saved is left as it is'
    assert_equal pdf, a.reload.read
  end

  test 'a photo is made smaller before it is saved, and kept a year from when it was sent' do
    photo = camera_photo
    sent = 10.days.ago
    row = keep('MSGPHOTO0001', photo, mime: 'image/jpeg', message_at: sent)

    assert_equal 'image', row.kind
    assert_equal 'image/jpeg', row.content_type
    assert_equal photo.bytesize, row.original_size
    assert_operator row.byte_size, :<, photo.bytesize * 0.9
    assert_in_delta (sent + 365.days).to_i, row.expires_at.to_i, 2
    width = Open3.capture2('identify', '-format', '%w', 'jpg:-', stdin_data: row.read, binmode: true).first.to_i
    assert_equal 1600, width
  end

  test 'a PNG with see-through parts stays a PNG' do
    logo = camera_photo('png', alpha: true)
    row = keep('MSGLOGO00001', logo, mime: 'image/png')
    assert_equal 'image/png', row.content_type
    assert_equal logo.bytesize, row.byte_size
  end

  test 'what is past its keeping time or too big is not saved' do
    old = keep('MSGVIDEO0001', 'video-bytes', mime: 'video/mp4', message_at: 100.days.ago)
    assert_equal 'skipped', old.status
    assert_nil old.sha256

    voice = keep('MSGVOICE0001', 'ogg-bytes', mime: 'audio/ogg; codecs=opus', message_at: 100.days.ago)
    assert_equal ['stored', 'audio', 'audio/ogg'], [voice.status, voice.kind, voice.content_type]

    ENV['WHATSAPP_MEDIA_MAX_MB'] = '1'
    big = keep('MSGBIG000001', 'x' * 1_100_000)
    assert_equal 'skipped', big.status
    assert_equal 1_100_000, big.original_size
    assert_empty objects.select { |o| File.size(o) > 1_000_000 }

    ENV['WHATSAPP_MEDIA_KEEP_DAYS'] = 'video=200,document=30'
    assert_equal 'stored', keep('MSGVIDEO0002', 'video-2', mime: 'video/mp4', message_at: 100.days.ago).status
    assert_equal 30, WhatsappMediaFile.keep_days['document']
  end

  test 'the nightly prune deletes an object only when no message points at it any more' do
    shared = 'shared photo bytes'
    old = keep('MSGOLD000001', shared, mime: 'image/webp', message_at: 365.days.ago + 1.hour)
    keep('MSGNEW000001', shared, mime: 'image/webp', message_at: 2.days.ago)
    lone = keep('MSGLONE00001', 'lonely photo', mime: 'image/webp', message_at: 365.days.ago + 1.hour)
    assert_equal 2, objects.size

    travel 2.hours do
      assert_equal 2, WhatsappMediaFile.prune!
    end
    assert_nil WhatsappMediaFile.find_by(id: [old.id, lone.id])
    assert_equal 1, objects.size, 'the shared photo stays for the message still kept'
    assert_equal shared, WhatsappMediaFile.find_by(message_id: 'MSGNEW000001').read
  end

  test 'a removed number’s files go a month after its last change' do
    row = keep('MSGGONE00001', 'pdf of a removed number')
    row.update_columns(instance: 'mocpos-removed', updated_at: 31.days.ago)
    assert_equal 1, WhatsappMediaFile.prune!
    assert_empty objects
  end

  test 'a file missing from the store is saved again on the next open' do
    row = keep('MSGMISS00001', 'pdf bytes')
    FileUtils.rm_f(objects)
    assert_nil row.read
    assert_equal 'failed', row.reload.status
    assert WhatsappMediaFile.wanted?(row)
    assert_nil WhatsappMediaFile.found(@number.instance, 'MSGMISS00001')
  end

  test 'opening or sending queues a save; the job saves from the spooled bytes and removes them' do
    assert_enqueued_with(job: WhatsappMediaSaveJob) do
      WhatsappMediaFile.keep_later(@number, 'MSGLATER0001', data: 'spooled pdf', mime: 'application/pdf', name: 'a.pdf')
    end
    number_id, id, spool, meta = enqueued_jobs.last[:args]
    assert File.file?(spool)
    WhatsappMediaSaveJob.perform_now(number_id, id, spool, meta)

    row = WhatsappMediaFile.found(@number.instance, 'MSGLATER0001')
    assert_equal ['spooled pdf', 'a.pdf'], [row.read, row.file_name]
    refute File.exist?(spool)

    assert_no_enqueued_jobs only: WhatsappMediaSaveJob do
      WhatsappMediaFile.keep_later(@number, 'MSGLATER0001', data: 'again')
    end
  end

  test 'a job without bytes fetches the file from WhatsApp' do
    FakeEvolution.start!
    FakeEvolution.media_files['MSGFETCH0001'] = { 'base64' => Base64.strict_encode64('voice'), 'mimetype' => 'audio/ogg; codecs=opus' }
    WhatsappMediaSaveJob.perform_now(@number.id, 'MSGFETCH0001', nil, { 'kind' => 'audio' })
    row = WhatsappMediaFile.found(@number.instance, 'MSGFETCH0001')
    assert_equal %w[audio audio/ogg voice], [row.kind, row.content_type, row.read]
  ensure
    FakeEvolution.stop!
  end

  test 'nothing is saved while the store is off' do
    ENV['WHATSAPP_MEDIA_STORE'] = 'off'
    assert_nil keep('MSGOFF000001', 'pdf')
    assert_no_enqueued_jobs { WhatsappMediaFile.keep_later(@number, 'MSGOFF000001', data: 'pdf') }
  end

  test 'usage counts every message but the space of each content once' do
    keep('MSGU00000001', 'a' * 1000)
    keep('MSGU00000002', 'a' * 1000)
    keep('MSGU00000003', 'b' * 500, mime: 'audio/ogg')
    usage = WhatsappMediaFile.usage(COMPANY)
    assert_equal 3, usage[:files]
    assert_equal({ files: 2, bytes: 2000, original: 2000 }, usage[:kinds]['document'])
    assert_equal 2500, usage[:bytes]
    assert_equal 1500, usage[:space]
  end
end
