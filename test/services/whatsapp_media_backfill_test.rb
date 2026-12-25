# frozen_string_literal: true

require 'test_helper'
require 'minitest/mock'

# "Save older media" (WhatsappMediaBackfill) against FakeEvolution: documents
# first, then photos, voice notes and videos, newest first; group chats only
# when asked; a trial stops at its limit; files WhatsApp no longer has are
# marked gone; Pause ends the run's chain of jobs; it waits while the phone
# is not linked, and after the day's limit. Each step is run directly
# (.work), as WhatsappMediaBackfillJob would.
class WhatsappMediaBackfillTest < ActiveSupport::TestCase
  COMPANY = 'test'
  CHAT = '923004445555@s.whatsapp.net'
  GROUP = '120363000000000001@g.us'

  setup do
    @saved_env = ENV.to_h.slice('WHATSAPP_MEDIA_STORE', 'WHATSAPP_MEDIA_BACKFILL_PER_DAY', 'WHATSAPP_MEDIA_BACKFILL_HOURS')
    ENV['WHATSAPP_MEDIA_STORE'] = 'disk'
    @dir = Dir.mktmpdir('wa-media')
    WhatsappMediaStore.root = @dir
    FakeEvolution.start!
    EvolutionApi.forget_instances
    @number = WhatsappNumber.for_company(COMPANY).first
    FakeEvolution.link(@number.instance, phone: '923001112222')
  end

  teardown do
    FakeEvolution.stop!
    %w[WHATSAPP_MEDIA_STORE WHATSAPP_MEDIA_BACKFILL_PER_DAY WHATSAPP_MEDIA_BACKFILL_HOURS].each { |k| ENV.delete(k) }
    @saved_env.each { |k, v| ENV[k] = v }
    WhatsappMediaStore.root = nil
    FileUtils.rm_rf(@dir)
  end

  def media(type, at, jid: CHAT, data: SecureRandom.hex(10), **opts)
    FakeEvolution.add_media(@number.instance, jid, type: type, at: at, data: data, **opts)
  end

  def run_steps(times = 20)
    times.times do
      token = WhatsappMediaBackfill.state(@number)['run']
      break unless token

      WhatsappMediaBackfill.work(@number, token)
    end
    WhatsappMediaBackfill.state(@number)
  end

  def saved_ids
    WhatsappMediaFile.stored.where(instance: @number.instance).order(:id).pluck(:message_id)
  end

  test 'documents first, then photos, voice notes and videos; groups left out unless asked' do
    photo = media('imageMessage', 3.days.ago)
    doc = media('documentMessage', 5.days.ago, mimetype: 'application/pdf', file_name: 'Plan.pdf')
    voice = media('audioMessage', 1.day.ago, mimetype: 'audio/ogg; codecs=opus')
    video = media('videoMessage', 2.days.ago, mimetype: 'video/mp4')
    in_group = media('imageMessage', 1.hour.ago, jid: GROUP)

    assert_enqueued_with(job: WhatsappMediaBackfillJob) { WhatsappMediaBackfill.start!(@number) }
    state = run_steps

    assert_equal 'done', state['state']
    assert_equal [doc, photo, voice, video], saved_ids
    refute_includes saved_ids, in_group
    assert_equal 4, state['saved']
    row = WhatsappMediaFile.find_by(message_id: doc)
    assert_equal ['Plan.pdf', CHAT, 'document'], [row.file_name, row.chat_jid, row.kind]
    assert_in_delta 5.days.ago.to_i, row.message_at.to_i, 5
    assert state['auto'], 'a full run tops up every night'

    WhatsappMediaBackfill.start!(@number, groups: true)
    assert_equal 1, run_steps['saved'], 'a second run only saves what is new: the group photo'
    assert_includes saved_ids, in_group
  end

  test 'a trial stops after its limit and does not top up' do
    7.times { |i| media('documentMessage', (i + 1).hours.ago, mimetype: 'application/pdf') }
    WhatsappMediaBackfill.start!(@number, limit: 3)
    state = run_steps
    assert_equal ['done', 3], state.values_at('state', 'saved')
    refute state['auto']
    assert_equal 3, saved_ids.size
    assert_match(/Trial of 3 files/, WhatsappMediaBackfill.summary(@number)[:text])
  end

  test 'a file WhatsApp no longer has is marked gone, and tried again only later' do
    gone = FakeEvolution.add_media(@number.instance, CHAT, type: 'documentMessage', at: 2.days.ago)
    kept = media('documentMessage', 1.day.ago, mimetype: 'application/pdf')
    WhatsappMediaBackfill.start!(@number)
    state = run_steps

    assert_equal [1, 1], state.values_at('saved', 'gone')
    row = WhatsappMediaFile.find_by(message_id: gone)
    assert_equal ['gone', 1], [row.status, row.attempts]
    assert_equal [kept], saved_ids
    refute WhatsappMediaFile.wanted?(row), 'not again the same day'
    travel(WhatsappMediaFile::RETRY_AFTER + 1.minute) { assert WhatsappMediaFile.wanted?(row.reload) }
  end

  test 'videos older than they are kept for are not fetched at all' do
    media('videoMessage', 100.days.ago, mimetype: 'video/mp4')
    fresh = media('videoMessage', 10.days.ago, mimetype: 'video/mp4')
    big = media('videoMessage', 5.days.ago, mimetype: 'video/mp4', size: 200.megabytes)
    WhatsappMediaBackfill.start!(@number)
    state = run_steps
    assert_equal [fresh], saved_ids
    assert_equal 1, state['skipped'], 'the 200 MB video'
    fetched = FakeEvolution.calls.count { |verb, path| verb == :post && path.include?('getBase64') }
    assert_equal 1, fetched
    refute_includes saved_ids, big
  end

  test 'Pause ends the chain; Resume carries on from where it was' do
    12.times { |i| media('documentMessage', (i + 1).hours.ago, mimetype: 'application/pdf') }
    run = WhatsappMediaBackfill.start!(@number)
    WhatsappMediaBackfill.work(@number, run['run'])
    assert_equal 5, saved_ids.size

    WhatsappMediaBackfill.pause!(@number)
    assert_no_enqueued_jobs(only: WhatsappMediaBackfillJob) { WhatsappMediaBackfill.work(@number, run['run']) }
    assert_equal 5, saved_ids.size, 'the old run’s job did nothing'
    assert_equal 'paused', WhatsappMediaBackfill.state(@number.reload)['state']

    WhatsappMediaBackfill.resume!(@number)
    assert_equal ['done', 12], run_steps.values_at('state', 'saved')
    assert_equal 12, saved_ids.size
  end

  test 'a step whose run was paused meanwhile does not write over the pause' do
    3.times { |i| media('documentMessage', (i + 1).hours.ago) }
    run = WhatsappMediaBackfill.start!(@number)
    stale = WhatsappNumber.find(@number.id) # the job's copy, read before Pause
    WhatsappMediaBackfill.pause!(@number)
    stale.media_backfill = WhatsappMediaBackfill.state(stale).merge('run' => run['run'], 'state' => 'running')
    WhatsappMediaBackfill.work(stale, run['run'])
    assert_equal 'paused', WhatsappMediaBackfill.state(@number.reload)['state']
  end

  test 'it waits while the phone is not linked, and after the day’s limit' do
    media('documentMessage', 1.hour.ago)
    FakeEvolution.instances[@number.instance].state = 'close'
    run = WhatsappMediaBackfill.start!(@number)
    assert_enqueued_with(job: WhatsappMediaBackfillJob) { WhatsappMediaBackfill.work(@number, run['run']) }
    state = WhatsappMediaBackfill.state(@number)
    assert_equal 'waiting', state['state']
    assert_match(/linked/, state['error'])
    assert_empty saved_ids

    FakeEvolution.instances[@number.instance].state = 'open'
    ENV['WHATSAPP_MEDIA_BACKFILL_PER_DAY'] = '1'
    media('documentMessage', 2.hours.ago)
    WhatsappMediaBackfill.work(@number, run['run'])
    WhatsappMediaBackfill.work(@number, run['run'])
    state = WhatsappMediaBackfill.state(@number)
    assert_equal 1, saved_ids.size
    assert_equal 'waiting', state['state']
    assert_match(/today/, state['error'])
    assert_operator Time.zone.parse(state['next_at']), :>, Time.current
  end

  test 'outside the allowed hours it waits for them' do
    media('documentMessage', 1.hour.ago)
    now = Time.current.in_time_zone(EmailSchedule::ZONE)
    ENV['WHATSAPP_MEDIA_BACKFILL_HOURS'] = "#{(now.hour + 2) % 24}-#{(now.hour + 4) % 24}"
    run = WhatsappMediaBackfill.start!(@number)
    WhatsappMediaBackfill.work(@number, run['run'])
    state = WhatsappMediaBackfill.state(@number)
    assert_equal 'waiting', state['state']
    assert_empty saved_ids
    assert_equal (now.hour + 2) % 24, Time.zone.parse(state['next_at']).in_time_zone(EmailSchedule::ZONE).hour
  end

  test 'every night a finished full run is topped up, and a stuck run restarted' do
    media('documentMessage', 1.hour.ago)
    WhatsappMediaBackfill.start!(@number)
    first = run_steps
    assert_enqueued_with(job: WhatsappMediaBackfillJob) { WhatsappMediaBackfill.nightly! }
    topup = WhatsappMediaBackfill.state(@number.reload)
    assert_equal 'running', topup['state']
    assert_in_delta Time.zone.parse(first['started_at']).to_i - 1.day.to_i, Time.zone.parse(topup['since']).to_i, 5

    travel(2.hours) do
      old_token = topup['run']
      WhatsappMediaBackfill.nightly!
      refute_equal old_token, WhatsappMediaBackfill.state(@number.reload)['run'], 'restarted: its jobs were lost'
    end
  end

  test 'an official number goes through its own saved messages' do
    cloud = WhatsappNumber.create!(company: COMPANY, label: 'Official', instance: "cloud-#{SecureRandom.hex(3)}",
                                   provider: 'cloud', phone_number_id: '5550001112223', waba_id: '777000111',
                                   access_token: 'token')
    WhatsappMessage.create!(company: COMPANY, whatsapp_number_id: cloud.id, instance: cloud.instance, message_id: 'wamid.DOC1',
                            remote_jid: CHAT, kind: 'document', media: true, media_ref: 'MEDIA1', file_name: 'Quote.pdf',
                            sent_at: 2.days.ago)
    gateway = Object.new
    def gateway.connected? = true
    def gateway.media(_id) = { 'base64' => Base64.strict_encode64('%PDF quote'), 'mimetype' => 'application/pdf' }
    cloud.stub(:gateway, gateway) do
      WhatsappMediaBackfill.start!(cloud)
      6.times { WhatsappMediaBackfill.work(cloud, WhatsappMediaBackfill.state(cloud)['run']) if WhatsappMediaBackfill.state(cloud)['run'] }
    end
    row = WhatsappMediaFile.found(cloud.instance, 'wamid.DOC1')
    assert_equal ['Quote.pdf', '%PDF quote'], [row.file_name, row.read]
  end
end
