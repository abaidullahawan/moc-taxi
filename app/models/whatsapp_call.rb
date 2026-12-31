# frozen_string_literal: true

# A WhatsApp voice call on an official number (WhatsApp Cloud API calling),
# or on a QR-linked number through the wa_voice service (WaVoice; #voice?,
# its events in WaVoiceEvents, the audio in the every-page ringer).
# On an official number the browser carries the audio (WebRTC, in the chat
# dock); the app only relays the session descriptions between the browser
# and Meta and keeps this record of the call.
#
# Incoming (direction 'inbound'): Meta's "connect" webhook (WhatsappCloudEvents)
# makes the row with the caller's SDP offer and rings every dock watching the
# number. The first user to press Answer claims it (#claim!), their browser
# answers the offer, and WhatsappChatsController#accept_call sends Meta
# pre_accept + accept.
#   ringing → answering (claimed) → answered → ended
#   ringing → rejected (declined in the app) | missed (caller gave up / timed out)
#
# Outgoing ('outbound'): the agent's Call button. The browser makes the offer,
# Meta answers it on the "connect" webhook, and RINGING / ACCEPTED / REJECTED
# arrive as statuses.
#   calling → ringing → answered → ended;  rejected | missed | failed
#
# Every change is broadcast to the docks (WhatsappLive streams) as
#   { type: 'call', event:, call: #as_event } (+ sdp: for the outbound answer)
# and an ended call leaves a line in the chat ("📞 Voice call · 2:31").
#
# Calls made or answered on a QR-linked number's own phone are here too, from
# the phone's call log (WhatsappPhoneCalls): no user on them, and remote_jid
# when the other side is a group or a private LID with no known phone.
#
# Central database over utf8mb4, like WhatsappMessage (push names carry emoji).
class WhatsappCall < ApplicationRecord
  establish_connection(
    ActiveRecord::Base.configurations.configs_for(env_name: Rails.env, name: 'primary')
                      .configuration_hash.merge(encoding: 'utf8mb4', collation: 'utf8mb4_unicode_ci')
  )

  STATUSES = %w[calling ringing answering answered ended rejected missed failed].freeze
  OPEN = %w[calling ringing answering answered].freeze
  # Meta gives up on an unanswered call after about a minute.
  RING_FOR = 75.seconds
  # An answered call still open after this has ended without the app hearing.
  LONGEST = 4.hours
  # The error of an incoming call picked up on the phone itself (or another
  # linked device) rather than in the CRM (WaVoiceEvents#outcome): it ended
  # 'ended', but nobody here knows who talked or for how long.
  ANSWERED_ON_PHONE = 'Answered on the phone'
  RECORDING_FORMATS = %w[m4a wav].freeze

  belongs_to :whatsapp_number, optional: true

  validates :call_id, :instance, :company, :direction, presence: true
  validates :direction, inclusion: { in: %w[inbound outbound] }
  validates :status, inclusion: { in: STATUSES }

  scope :open_calls, -> { where(status: OPEN) }

  def inbound?
    direction == 'inbound'
  end

  def open?
    OPEN.include?(status)
  end

  def jid
    phone.present? ? "#{phone}@s.whatsapp.net" : self[:remote_jid].presence
  end

  # False on a database not migrated yet.
  def video?
    has_attribute?(:video) && self[:video] == true
  end

  def group?
    jid.to_s.end_with?('@g.us')
  end

  # The phone behind an address: its own digits, or for a private LID the one
  # the dock has learnt for it (WhatsappMentions.remember) or a saved message
  # names. nil when unknown. No tenant database, no gateway: the webhook asks.
  def self.phone_for(instance, jid)
    phone = WhatsappInbox.phone_of(jid)
    return phone if phone || !jid.to_s.end_with?('@lid')

    WhatsappCache.store.read(WhatsappMentions.cache_key(instance, jid)).presence ||
      WhatsappMessage.where(instance: instance, remote_jid: jid).where.not(phone: nil).pick(:phone)
  end

  # Incoming calls still ringing for number, newest first: what a dock opened
  # while the phone rings needs to show.
  def self.ringing_for(number)
    where(instance: number.instance, direction: 'inbound', status: 'ringing')
      .where(created_at: RING_FOR.ago..).order(created_at: :desc)
  end

  # Takes a ringing incoming call for user_id. Only one user can: true for the
  # one who got it, false for everyone after.
  def claim!(user_id)
    taken = self.class.where(id: id, status: 'ringing')
                .update_all(status: 'answering', answered_by_user_id: user_id, updated_at: Time.current)
    return false unless taken == 1

    reload
    broadcast('claimed')
    true
  end

  # Moves to status unless the call is already over; returns whether it did.
  def move_to!(status, **attrs)
    return false unless open?

    update!(attrs.merge(status: status))
    true
  end

  # The end of a call: Meta's terminate webhook, or the app's own decline /
  # hang-up (whichever comes first; the later one changes nothing). Answered
  # calls end 'ended', unanswered ones 'missed', unless final says otherwise
  # ('rejected' for a decline). Broadcast and logged into the chat once.
  def finish!(duration: nil, error: nil, failed: false, final: nil)
    return false unless open?

    final ||= if failed && status != 'answered' then 'failed'
              elsif %w[answered answering].include?(status) || duration.to_i.positive? then 'ended'
              else 'missed'
              end
    duration ||= (Time.current - answered_at).round if final == 'ended' && answered_at
    update!(status: final, ended_at: Time.current, duration: duration, error: error.presence&.first(255))
    broadcast('ended')
    log
    true
  end

  # The call's line in the chat and in the company's call log. again: both are
  # there already and get what has been learnt since (WhatsappPhoneCalls.settle).
  def log(again: false)
    log_in_chat(again: again)
    log_in_call_log
  end

  # The company's call log (CallLog) gets the call too, on its own database.
  def log_in_call_log
    WhatsappCallLogJob.perform_later(id)
  rescue StandardError => e
    Rails.logger.warn("[WhatsappCall] #{call_id} not queued for the call log: #{e.class}: #{e.message}")
  end

  # What a dock needs to show the call.
  def as_event
    {
      id: call_id, direction: direction, status: status, phone: phone, jid: jid, name: push_name.presence,
      number_id: whatsapp_number_id, at: created_at&.iso8601, answered_at: answered_at&.iso8601,
      duration: duration, answered_by: answered_by_user_id, error: error,
      # On a QR-linked number (WaVoice): the every-page ringer carries it,
      # not the chat box's WebRTC.
      voice: voice?
    }
  end

  def voice?
    number = whatsapp_number || WhatsappNumber.find_by(instance: instance)
    !!number && !number.cloud?
  end

  # Who may hear and delete any of the company's recordings: those who run
  # Settings → WhatsApp (WhatsappAdmin). Others hear their own calls, and the
  # calls of the number they are assigned to (WhatsappChatsController#call_recording).
  def self.recordings_admin?(user)
    !!user && (user.super_admin? || user.admin? || user.developer?)
  end

  def answered_on_phone?
    status == 'ended' && error == ANSWERED_ON_PHONE
  end

  # wa_voice has a recording of the call ("Record calls" was on; WaVoiceEvents
  # "recorded"). The file is fetched from it when played (WaVoice#recording).
  def recording?
    has_attribute?(:recording_format) && RECORDING_FORMATS.include?(recording_format)
  end

  def recording_type
    recording_format == 'wav' ? 'audio/wav' : 'audio/mp4'
  end

  # To every dock on the number, and to docks limited to this customer's chat.
  def broadcast(event, extra = {})
    payload = { type: 'call', event: event, call: as_event }.merge(extra)
    ActionCable.server.broadcast(WhatsappLive.stream(instance), payload)
    ActionCable.server.broadcast(WhatsappLive.stream(instance, phone), payload) if phone.present?
  rescue StandardError => e
    Rails.logger.warn("[WhatsappCall] #{call_id} not broadcast: #{e.class}: #{e.message}")
  end

  # "📞 Voice call · 2:31" / "📞 Missed voice call" in the chat, as a message
  # (WhatsappMessage, kind 'call') so the dock and the lead card show it.
  def log_in_chat(again: false)
    return if phone.blank?

    number = whatsapp_number || WhatsappNumber.find_by(instance: instance)
    return unless number

    raw = as_message_record
    WhatsappMessage.store(number, raw, sent_by: (started_by_user_id || answered_by_user_id))
    event = again ? { type: 'changed', jids: [jid], id: raw['key']['id'] } : WhatsappLive.message_event(raw)
    if event
      ActionCable.server.broadcast(WhatsappLive.stream(instance), event)
      ActionCable.server.broadcast(WhatsappLive.stream(instance, phone), event)
    end
  rescue StandardError => e
    Rails.logger.warn("[WhatsappCall] #{call_id} not logged in the chat: #{e.class}: #{e.message}")
  end

  # The call as a message record, for the store and the thread. Evolution keeps
  # no calls, so a QR-linked number's thread takes them from here
  # (WhatsappCallLog#thread_calls).
  def as_message_record
    id = "call-#{call_id}".first(100)
    at = (ended_at || created_at || Time.current).to_i
    {
      'key' => { 'id' => id, 'remoteJid' => jid, 'fromMe' => !inbound? },
      'pushName' => (push_name if inbound?), 'messageTimestamp' => at,
      'stored' => { id: id, from_me: !inbound?, author: nil, text: chat_line, media: false,
                    kind: 'call', file_name: nil, thumb: nil, ts: at, at: Time.zone.at(at).iso8601,
                    status: (inbound? ? nil : 'read') }
    }
  end

  def chat_line
    way = inbound? ? 'Incoming' : 'Outgoing'
    icon, call = video? ? ['🎥', 'video call'] : ['📞', 'voice call']
    case outcome
    when 'answered'
      if duration.to_i.positive? then "#{icon} #{way} #{call} · #{format('%d:%02d', duration / 60, duration % 60)}"
      elsif answered_on_phone? then "#{icon} #{way} #{call} · answered on the phone"
      else "#{icon} #{way} #{call}"
      end
    when 'declined' then inbound? ? "#{icon} Declined #{call}" : "#{icon} #{call.capitalize} declined"
    when 'failed' then "#{icon} #{way} #{call} failed"
    else inbound? ? "#{icon} Missed #{call}" : "#{icon} #{call.capitalize} not answered"
    end
  end

  # How the call reads in a list: 'ongoing', 'answered', 'declined', 'failed',
  # 'missed' (incoming) or 'unanswered' (outgoing). One still "ringing" long
  # after it started ended without anyone telling the app.
  def outcome
    return 'ongoing' if open? && created_at && created_at > (answered_at ? LONGEST : RING_FOR).ago

    case status
    when 'ended', 'answered' then 'answered'
    when 'rejected' then 'declined'
    when 'failed' then 'failed'
    else inbound? ? 'missed' : 'unanswered'
    end
  end
end
