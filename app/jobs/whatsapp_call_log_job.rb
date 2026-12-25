# frozen_string_literal: true

# Writes a finished WhatsApp call (WhatsappCall#finish!, official numbers)
# into the company's call log (CallLog, channel 'whatsapp'): the customer's
# number, the WhatsApp number it was on (own_number), who on the team made or
# answered it, how long it lasted. The lead is found by its phone, as for any
# call (CallLog#link_to_lead_by_phone).
#
# Once per call: external_id "wa:<Meta's call id>" is unique, so a second run
# (Meta's terminate webhook after the app's own hang-up) changes nothing.
#
# Runs under ActiveJobTenantLock (it switches tenant databases).
class WhatsappCallLogJob < ApplicationJob
  queue_as :default

  def perform(call_id)
    call = WhatsappCall.find_by(id: call_id)
    return if call.nil? || call.open? || call.phone.blank?

    number = call.whatsapp_number || WhatsappNumber.find_by(instance: call.instance)
    ActiveRecord::Base.establish_connection(call.company.to_sym)
    external_id = "wa:#{call.call_id}".first(128)
    return if CallLog.with_deleted.exists?(external_id: external_id)

    log = CallLog.new(self.class.attributes_for(call, number).merge(external_id: external_id))
    log.save!
  rescue ActiveRecord::RecordNotUnique
    nil # logged by a run at the same moment
  end

  # The call log line for call, on number (the WhatsappNumber it was on).
  def self.attributes_for(call, number)
    {
      caller_name: call.push_name.presence || "+#{call.phone}",
      phone_number: "+#{call.phone}",
      own_number: (number&.phone.present? ? "+#{number.phone}" : number&.label.to_s.first(30).presence),
      channel: 'whatsapp',
      call_type: call_type(call),
      duration: call.duration.to_i,
      called_at: call.created_at,
      user_id: call.inbound? ? call.answered_by_user_id : call.started_by_user_id,
      notes: notes(call, number)
    }
  end

  def self.call_type(call)
    return 'OUTGOING' unless call.inbound?

    call.status == 'ended' ? 'INCOMING' : 'MISSED'
  end

  # "WhatsApp voice call on Sales · declined", for the log's notes.
  def self.notes(call, number)
    outcome =
      case call.status
      when 'ended' then ('answered on the phone (length unknown)' if call.answered_on_phone?)
      when 'rejected' then call.inbound? ? 'declined in the app' : 'declined by the customer'
      when 'failed' then ['failed', call.error.presence].compact.join(': ')
      else call.inbound? ? 'not answered' : 'not answered by the customer'
      end
    ["WhatsApp voice call#{" on #{number.label}" if number&.label.present?}", outcome].compact.join(' · ')
  end
end
