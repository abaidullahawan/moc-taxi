# frozen_string_literal: true

# A saved copy of one WhatsApp message's photo, video, voice note or document,
# so it can still be opened after WhatsApp drops it from its servers (a few
# weeks after it was sent). The chat dock serves it from here first
# (WhatsappChatsController#file) and only asks WhatsApp when it is not saved.
#
# Files are saved:
#   * when someone opens one in the CRM, or sends one from it (.keep_later,
#     then WhatsappMediaSaveJob, off the request);
#   * by "Save older media" on Settings → WhatsApp (WhatsappMediaBackfill),
#     which also goes back over media from before -- WhatsApp asks the phone
#     to send again what its servers no longer have, so no new link is needed.
#
# Smaller storage:
#   * one copy per content: the object is named by the sha256 of the bytes
#     WhatsApp gave (WhatsappMediaStore.key_for), and every message with that
#     file points at it;
#   * photos are shrunk first (WhatsappMediaShrink);
#   * each kind is kept for a time (.keep_days; documents for good), and
#     WhatsappMediaPruneJob drops what is past it every night, deleting an
#     object once no message points at it any more.
#
# One row per message (unique instance + message_id), whatever happened:
#   stored   the file is in the store (sha256, byte_size)
#   gone     WhatsApp no longer has it and the phone did not send it again;
#            tried again later, up to MAX_ATTEMPTS times
#   failed   it could not be fetched or saved just now; tried again later
#   skipped  too big (MAX_MB), or already past its kind's keeping time
#
# Central database, like WhatsappMessage, over utf8mb4 (file names carry
# emoji). `company` is the tenant's connection key.
class WhatsappMediaFile < ApplicationRecord
  establish_connection(
    ActiveRecord::Base.configurations.configs_for(env_name: Rails.env, name: 'primary')
                      .configuration_hash.merge(encoding: 'utf8mb4', collation: 'utf8mb4_unicode_ci')
  )

  KINDS = %w[document image audio video].freeze
  KIND_NAMES = { 'document' => 'Documents', 'image' => 'Photos', 'audio' => 'Voice notes', 'video' => 'Videos' }.freeze
  STATUSES = %w[stored gone failed skipped].freeze
  # Days each kind is kept after its message was sent; nil = for good.
  # WHATSAPP_MEDIA_KEEP_DAYS overrides any of them: "image=365,video=60,
  # document=0" (0 = for good).
  KEEP_DAYS = { 'document' => nil, 'image' => 365, 'audio' => 180, 'video' => 90 }.freeze
  # Bigger files are not saved (WHATSAPP_MEDIA_MAX_MB): the whole file passes
  # through memory as base64 on its way from the gateway.
  MAX_MB = 64
  MAX_ATTEMPTS = 3
  RETRY_AFTER = 1.day
  # A removed number's files are dropped this long after its last change.
  ORPHAN_AFTER = 30.days
  # Rows that only say a file could not be saved are forgotten after this.
  MARKERS_KEPT = 90.days
  SPOOL = 'tmp/whatsapp_media_spool'

  scope :stored, -> { where(status: 'stored') }

  def self.keep_days
    ENV['WHATSAPP_MEDIA_KEEP_DAYS'].to_s.split(',').each_with_object(KEEP_DAYS.dup) do |pair, days|
      kind, value = pair.split('=', 2).map(&:strip)
      next unless KEEP_DAYS.key?(kind) && value.to_s.match?(/\A\d+\z/)

      days[kind] = value.to_i.positive? ? value.to_i : nil
    end
  end

  def self.max_bytes
    mb = ENV['WHATSAPP_MEDIA_MAX_MB'].to_i
    (mb.positive? ? mb : MAX_MB).megabytes
  end

  # When a file of kind sent at `at` stops being kept; nil for good.
  def self.expiry(kind, at)
    days = keep_days[kind]
    days && at && (at + days.days)
  end

  def self.kind_for(mime)
    case mime.to_s
    when %r{\Aimage/} then 'image'
    when %r{\Aaudio/} then 'audio'
    when %r{\Avideo/} then 'video'
    else 'document'
    end
  end

  def self.clean_mime(mime)
    mime.to_s.split(';').first.to_s.strip.downcase.presence || 'application/octet-stream'
  end

  # The saved file of message_id on instance, or nil.
  def self.found(instance, message_id)
    return unless WhatsappMediaStore.enabled?

    stored.find_by(instance: instance.to_s, message_id: message_id.to_s)
  rescue ActiveRecord::ActiveRecordError => e
    Rails.logger.warn("[WhatsappMediaFile] lookup #{message_id}: #{e.class}: #{e.message}")
    nil
  end

  # Whether message_id still needs saving: never tried, or tried and worth
  # another go.
  def self.wanted?(row)
    return true if row.nil?
    return false if %w[stored skipped].include?(row.status)

    row.attempts < MAX_ATTEMPTS && row.updated_at < RETRY_AFTER.ago
  end

  # Saves data (what WhatsApp gave for message_id on number) and returns its
  # row. Does nothing for a message whose file is already saved.
  def self.keep!(number, message_id, data, mime:, name: nil, kind: nil, chat_jid: nil, message_at: nil)
    return unless number && WhatsappMediaStore.enabled? && message_id.present?

    mime = clean_mime(mime)
    kind = KINDS.include?(kind.to_s) ? kind.to_s : kind_for(mime)
    row = find_or_initialize_by(instance: number.instance, message_id: message_id.to_s)
    return row if row.status == 'stored'

    row.assign_attributes(company: number.company, whatsapp_number_id: number.id, kind: kind,
                          chat_jid: chat_jid.presence || row.chat_jid,
                          file_name: name.to_s.first(255).presence || row.file_name,
                          message_at: message_at || row.message_at || Time.current)
    row.expires_at = expiry(kind, row.message_at)
    if row.expires_at&.past?
      return row.tap { |r| r.update!(status: 'skipped', error: 'Older than this kind of file is kept') }
    end
    if data.bytesize > max_bytes
      return row.tap { |r| r.update!(status: 'skipped', original_size: data.bytesize, error: "Over #{max_bytes / 1.megabyte} MB") }
    end

    sha = Digest::SHA256.hexdigest(data)
    same = stored.where(sha256: sha).where.not(id: row.id).first
    if same
      row.content_type = same.content_type
      row.byte_size = same.byte_size
    else
      body, type = kind == 'image' ? WhatsappMediaShrink.image(data, mime) : [data, mime]
      WhatsappMediaStore.write(WhatsappMediaStore.key_for(sha), body, type)
      row.content_type = type
      row.byte_size = body.bytesize
    end
    row.update!(sha256: sha, original_size: data.bytesize, status: 'stored', error: nil)
    row
  rescue ActiveRecord::RecordNotUnique
    # Saved by another worker at the same moment.
    find_by(instance: number.instance, message_id: message_id.to_s)
  end

  # Records that message_id's file could not be saved: gone (WhatsApp no
  # longer has it) or failed (try again later).
  def self.missed!(number, message_id, error, gone:, kind: nil, chat_jid: nil, message_at: nil)
    row = find_or_initialize_by(instance: number.instance, message_id: message_id.to_s)
    return row if row.status == 'stored'

    row.assign_attributes(company: number.company, whatsapp_number_id: number.id,
                          kind: KINDS.include?(kind.to_s) ? kind.to_s : (row.kind || 'document'),
                          chat_jid: chat_jid.presence || row.chat_jid, message_at: message_at || row.message_at,
                          status: gone ? 'gone' : 'failed', error: error.to_s.first(255),
                          attempts: row.attempts.to_i + 1)
    row.save!
    row
  rescue ActiveRecord::RecordNotUnique
    find_by(instance: number.instance, message_id: message_id.to_s)
  end

  # Saves message_id's file in the background (WhatsappMediaSaveJob), from
  # data when the caller has it (spooled to a file, so the bytes do not go
  # through Redis), else fetched from WhatsApp again. Never raises: saving
  # is a bonus to whatever the request was doing.
  def self.keep_later(number, message_id, data: nil, mime: nil, name: nil, kind: nil, chat_jid: nil, message_at: nil)
    return unless number && message_id.present? && WhatsappMediaStore.enabled?
    return if data && (data.empty? || data.bytesize > max_bytes)
    row = find_by(instance: number.instance, message_id: message_id.to_s)
    # With the bytes in hand, a file WhatsApp failed to give before is saved
    # now; without them, only one worth asking WhatsApp for again.
    return if data ? %w[stored skipped].include?(row&.status) : !wanted?(row)

    spool = nil
    if data
      FileUtils.mkdir_p(spool_dir)
      spool = spool_dir.join("#{SecureRandom.hex(12)}.bin").to_s
      File.binwrite(spool, data)
    end
    WhatsappMediaSaveJob.perform_later(number.id, message_id.to_s, spool,
                                       { 'mime' => mime, 'name' => name, 'kind' => kind, 'chat_jid' => chat_jid,
                                         'message_at' => message_at&.iso8601 }.compact)
  rescue StandardError => e
    Rails.logger.warn("[WhatsappMediaFile] not queued #{message_id}: #{e.class}: #{e.message}")
    FileUtils.rm_f(spool) if spool
    nil
  end

  def self.spool_dir
    Rails.root.join(SPOOL)
  end

  def self.spooled?(path)
    path.present? && File.expand_path(path).start_with?("#{spool_dir}/")
  end

  # Nightly: drops files past their keeping time, removed numbers' files, and
  # old "could not save" rows; deletes each object no stored row points at
  # any more. Returns how many rows went.
  def self.prune!(now: Time.current)
    dropped = drop(where('expires_at < ?', now))
    known = WhatsappNumber.distinct.pluck(:instance)
    orphans = where.not(instance: known).group(:instance).having('MAX(updated_at) < ?', now - ORPHAN_AFTER).pluck(:instance)
    dropped += drop(where(instance: orphans)) if orphans.any?
    dropped + where(status: %w[gone failed skipped]).where('updated_at < ?', now - MARKERS_KEPT).delete_all
  end

  def self.drop(scope, batch: 500)
    count = 0
    loop do
      rows = scope.limit(batch).pluck(:id, :sha256)
      break if rows.empty?

      where(id: rows.map(&:first)).delete_all
      shas = rows.filter_map(&:last).uniq
      kept = shas.empty? ? [] : stored.where(sha256: shas).distinct.pluck(:sha256)
      (shas - kept).each do |sha|
        WhatsappMediaStore.delete(WhatsappMediaStore.key_for(sha))
      rescue WhatsappMediaStore::Error => e
        Rails.logger.warn("[WhatsappMediaFile] object #{sha} not deleted: #{e.message}")
      end
      count += rows.size
    end
    count
  end

  # For Settings → WhatsApp: { kinds: { 'image' => { files:, bytes:, original: } },
  # files:, bytes: (what the company's messages would take one by one),
  # space: (what is actually stored, each content once), original: (as
  # WhatsApp gave them) }.
  def self.usage(company)
    rows = stored.where(company: company.to_s)
    kinds = rows.group(:kind).pluck(:kind, Arel.sql('COUNT(*)'), Arel.sql('SUM(byte_size)'), Arel.sql('SUM(original_size)'))
                .to_h { |kind, files, bytes, original| [kind, { files: files, bytes: bytes.to_i, original: original.to_i }] }
    space = connection.select_value(sanitize_sql_array([<<~SQL.squish, company.to_s])).to_i
      SELECT SUM(b) FROM (SELECT MAX(byte_size) AS b FROM whatsapp_media_files
      WHERE company = ? AND status = 'stored' GROUP BY sha256) AS objects
    SQL
    { kinds: kinds, files: kinds.values.sum { |k| k[:files] }, bytes: kinds.values.sum { |k| k[:bytes] },
      original: kinds.values.sum { |k| k[:original] }, space: space }
  end

  def object_key
    WhatsappMediaStore.key_for(sha256)
  end

  # The saved bytes; nil (and the row marked failed, so it is saved again)
  # when the store no longer has them.
  def read
    data = WhatsappMediaStore.read(object_key)
    # Dated back past RETRY_AFTER, so the next open saves it again at once.
    update_columns(status: 'failed', error: 'Missing from the store', attempts: 0, updated_at: RETRY_AFTER.ago - 1.minute) if data.nil?
    data
  end
end
