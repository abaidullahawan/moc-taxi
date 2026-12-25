# frozen_string_literal: true

# Every night: drops saved WhatsApp media past its keeping time
# (WhatsappMediaFile.prune!, which deletes each object no message points at
# any more), clears spooled files left behind by save jobs that never ran,
# and keeps "Save older media" going (WhatsappMediaBackfill.nightly!: a short
# run for each number whose full run is done, and a restart for a run whose
# jobs were lost).
#
# Without the tenant lock: central whatsapp_* tables and the store only.
class WhatsappMediaPruneJob < ApplicationJob
  queue_as :default
  self.tenant_lock = false

  CRON_NAME = 'whatsapp_media_prune'
  SPOOL_KEPT = 1.day

  def self.cron_hash
    enabled = !Rails.env.development? || ENV['WHATSAPP_MEDIA_CRON'] == '1'
    {
      CRON_NAME => {
        'cron' => "30 3 * * * #{EmailSchedule::ZONE}",
        'class' => name,
        'queue' => 'default',
        'status' => enabled ? 'enabled' : 'disabled',
        'description' => 'Drop saved WhatsApp media past its keeping time; save the day’s new media'
      }
    }
  end

  def perform(now = Time.current)
    return unless WhatsappMediaStore.enabled?

    dropped = WhatsappMediaFile.prune!(now: now)
    Dir.glob(WhatsappMediaFile.spool_dir.join('*.bin')).each do |path|
      File.delete(path) if File.mtime(path) < now - SPOOL_KEPT
    rescue SystemCallError
      nil
    end
    WhatsappMediaBackfill.nightly!
    Rails.logger.info("[WhatsappMediaPrune] #{dropped} rows dropped")
    dropped
  end
end
