# frozen_string_literal: true

# One step of "Save older media" for a number (WhatsappMediaBackfill.work):
# saves a few files, then queues the next step itself. token: the run it
# belongs to; a job of a run that was paused or started again does nothing.
#
# Without the tenant lock: central whatsapp_* tables, the gateway and the
# media store only. Not retried by Sidekiq: the run picks up again from its
# saved place (and WhatsappMediaPruneJob restarts a run whose jobs were lost).
class WhatsappMediaBackfillJob < ApplicationJob
  queue_as :default
  self.tenant_lock = false
  sidekiq_options retry: false if respond_to?(:sidekiq_options)

  RETRY_AFTER_CRASH = 5.minutes

  def perform(number_id, token)
    number = WhatsappNumber.find_by(id: number_id)
    return unless number && WhatsappMediaBackfill.available?(number)

    WhatsappMediaBackfill.work(number, token)
  rescue StandardError => e
    # Anything unforeseen: the run stays where it was and tries again later,
    # rather than its chain of jobs ending here.
    Rails.logger.error("[WhatsappMediaBackfill] #{number&.instance}: #{e.class}: #{e.message}")
    if number && WhatsappMediaBackfill.state(number)['run'] == token
      self.class.set(wait: RETRY_AFTER_CRASH).perform_later(number_id, token)
    end
  end
end
