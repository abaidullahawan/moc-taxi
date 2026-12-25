# frozen_string_literal: true

# Every minute (sidekiq-cron, registered through EmailSchedule.apply!): sends
# the WhatsApp messages whose time has come (WhatsappScheduledMessage).
#
# A number that is not connected is waited for, up to GRACE after the time
# picked; past that the message fails rather than arriving at an hour nobody
# chose. The same goes for a Sidekiq that was down. A send is never tried
# twice: a timeout can come back after WhatsApp already delivered the text.
#
# At most PER_RUN a minute from one number, so many picked for the same minute
# do not leave the phone in one burst; the rest follow a minute later.
#
# On the `pdf` queue without the tenant lock, like WhatsappWelcomeJob: it
# touches only the central database, and must not wait behind a long job.
class WhatsappScheduledMessagesJob < ApplicationJob
  queue_as :pdf
  self.tenant_lock = false
  sidekiq_options retry: false if respond_to?(:sidekiq_options)

  CRON_NAME = 'whatsapp_scheduled_messages'
  GRACE = 1.hour
  PER_RUN = 5
  # A row still 'sending' after this was cut off mid-send (a restart).
  STUCK_AFTER = 10.minutes

  def self.cron_hash
    {
      CRON_NAME => {
        'cron' => "* * * * * #{EmailSchedule::ZONE}",
        'class' => name,
        'queue' => 'pdf',
        'status' => 'enabled',
        'description' => 'Send the WhatsApp messages scheduled for this minute'
      }
    }
  end

  def perform
    now = Time.current
    close_interrupted(now)
    due = WhatsappScheduledMessage.here.waiting.where(send_at: ..now).order(:send_at, :id).to_a
    due.group_by(&:instance).each do |instance, rows|
      send_from(instance, rows, now)
    rescue StandardError => e
      # One number's trouble must not hold up the others.
      Rails.logger.error("[WhatsappScheduled] #{instance}: #{e.class}: #{e.message}")
    end
  end

  private

  def send_from(instance, rows, now)
    number = WhatsappNumber.find_by(instance: instance)
    return rows.each { |row| fail!(row, 'The WhatsApp number it was to go out from was removed.') } unless number

    late, rows = rows.partition { |row| row.send_at < now - GRACE }
    late.each { |row| fail!(row, 'WhatsApp was not connected at the time you picked, so it was not sent.') }
    return if rows.empty?

    gateway = connected_gateway(number) or return
    rows.first(PER_RUN).each { |row| deliver(row, number, gateway) }
  end

  # nil while the number is not linked or the gateway is down: next minute.
  def connected_gateway(number)
    return unless number.cloud? || EvolutionApi.configured?

    gateway = number.gateway
    gateway if gateway.state == 'open'
  rescue EvolutionApi::Error => e
    Rails.logger.warn("[WhatsappScheduled] #{number.instance}: not reachable: #{e.message}")
    nil
  end

  def deliver(row, number, gateway)
    return row.move('scheduled', 'replied') if row.cancel_on_reply? && row.replied_since?
    return unless row.move('scheduled', 'sending', claimed_at: Time.current)

    begin
      sent = gateway.send_text(number: row.jid, text: row.body)
    rescue StandardError => e
      return fail!(row, e.is_a?(EvolutionApi::Error) ? e.message : 'WhatsApp could not send it.', from: 'sending')
    end
    row.move('sending', 'sent', sent_at: Time.current, message_id: sent.dig('key', 'id').to_s.first(100).presence)
    keep(row, number, sent)
    Rails.logger.info("[WhatsappScheduled] #{number.instance}: ##{row.id} sent")
  end

  # Into the app's copy of the chat, under whoever scheduled it. Never fails
  # the job: the text is already on the customer's phone.
  def keep(row, number, sent)
    WhatsappMessage.store(number, sent, phone: row.phone, sent_by: row.created_by_id)
  rescue StandardError => e
    Rails.logger.warn("[WhatsappScheduled] ##{row.id} not saved: #{e.class}: #{e.message}")
  end

  def close_interrupted(now)
    WhatsappScheduledMessage.here.where(status: 'sending', claimed_at: ..(now - STUCK_AFTER)).each do |row|
      fail!(row, 'The server restarted while sending it. Check the chat: it may have gone out.', from: 'sending')
    end
  end

  # The person who scheduled it hears about it on their phone or browser too
  # (WebPushNotifier), since they are not looking at the chat.
  def fail!(row, reason, from: 'scheduled')
    return unless row.move(from, 'failed', error: reason.to_s.first(255))

    Rails.logger.warn("[WhatsappScheduled] #{row.instance}: ##{row.id} not sent: #{reason}")
    return unless row.created_by_id

    WebPushNotifier.deliver(row.created_by_id, title: 'Scheduled WhatsApp message not sent',
                                               body: "To #{row.chat_name || "+#{row.phone}"}: #{reason}".truncate(200),
                                               url: '/inbox/whatsapp', tag: "wa-scheduled-#{row.id}")
  rescue StandardError => e
    Rails.logger.warn("[WhatsappScheduled] ##{row.id} not notified: #{e.class}: #{e.message}")
  end
end
