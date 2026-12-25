# frozen_string_literal: true

# "Send later" in the WhatsApp chat dock (WhatsappScheduledMessage), part of
# WhatsappChatsController: a scheduled message goes to the chats, and from the
# number, that a message sent now would (#target_jid, #dock_number).
#
#   GET    scheduled             JSON { scheduled: [...] }: one chat's with
#                                ?jid= (and ?alt[]=), else every one on the
#                                numbers the user has the whole inbox of
#   POST   scheduled             { jid: or number:, text:, send_at: (ISO 8601),
#                                cancel_on_reply:, name: }
#   PATCH  scheduled/:id         { text:, send_at:, cancel_on_reply: }
#   DELETE scheduled/:id         cancels a waiting one; for one that was not
#                                sent, takes the notice away
# The last three answer { scheduled: } with the message as it now is.
module WhatsappScheduling
  extend ActiveSupport::Concern

  def scheduled
    rows = if params[:jid].present?
             require_jid
             return if performed?

             require_lead_chat unless inbox_user?
             return if performed?

             WhatsappScheduledMessage.for_chat(dock_number.instance, @jids, chat_phone(@jids))
           else
             return render_error('Only the whole inbox lists every chat.', :forbidden) unless inbox_user?

             WhatsappScheduledMessage.where(instance: scheduled_numbers.map(&:instance))
           end
    render json: { scheduled: scheduled_shapes(rows.shown.to_a) }
  rescue EvolutionApi::Error => e
    render_error(e.message, :service_unavailable)
  end

  def schedule
    send_at = scheduled_time or return
    jid = target_jid or return
    jids = [jid, *Array(params[:alt]).map(&:to_s).first(3)]
    phone = chat_phone(jids.first(1))
    problem = window_problem(dock_number, jids, phone, send_at)
    return render_error(problem, :unprocessable_entity) if problem

    row = WhatsappScheduledMessage.new(
      company: whatsapp_delivery_company, whatsapp_number_id: dock_number.id, instance: dock_number.instance,
      jid: jid, phone: phone, chat_name: params[:name], body: params[:text], send_at: send_at,
      # In a group anyone's message would call it off.
      cancel_on_reply: !jid.end_with?('@g.us') && scheduled_flag(params.fetch(:cancel_on_reply, true)),
      created_by_id: current_user.id
    )
    save_scheduled(row)
  rescue EvolutionApi::Error => e
    render_error(e.message, :service_unavailable)
  end

  def reschedule
    row = find_scheduled or return
    send_at = scheduled_time or return
    number = whatsapp_numbers.find { |n| n.id == row.whatsapp_number_id }
    problem = number && window_problem(number, [row.jid], row.phone, send_at)
    return render_error(problem, :unprocessable_entity) if problem

    # Locked, so the job cannot send the old text while this saves the new.
    row.with_lock do
      return render_error('It is too late to change this message.', :conflict) unless row.status == 'scheduled'

      row.assign_attributes(body: params[:text], send_at: send_at)
      row.cancel_on_reply = !row.group? && scheduled_flag(params[:cancel_on_reply]) if params.key?(:cancel_on_reply)
      save_scheduled(row)
    end
  end

  def unschedule
    row = find_scheduled or return
    if %w[failed replied].include?(row.status)
      row.update_columns(dismissed_at: Time.current)
    elsif row.status != 'cancelled' && !row.move('scheduled', 'cancelled', cancelled_by_id: current_user.id)
      return render_error('It is too late to cancel: the message has been sent or is being sent.', :conflict)
    end
    render json: { scheduled: scheduled_shapes([row]).first }
  end

  private

  def save_scheduled(row)
    return render_error(row.errors.full_messages.first, :unprocessable_entity) unless row.save

    render json: { scheduled: scheduled_shapes([row]).first }
  end

  # The numbers whose every scheduled message the user may see: those in the
  # dock's list (one, or all of them in "All numbers").
  def scheduled_numbers
    all_numbers? ? whatsapp_numbers : [dock_number]
  end

  # ?id='s message, if the user could open its chat; else renders and nil.
  def find_scheduled
    row = WhatsappScheduledMessage.find_by(id: params[:id], company: whatsapp_delivery_company)
    allowed = row && (all_inboxes? || own_inbox_number&.id == row.whatsapp_number_id ||
                      (row.phone.present? && lead_number(row.phone).present?))
    return row if allowed

    render_error('That scheduled message was not found.', :not_found)
    nil
  end

  def scheduled_time
    Time.iso8601(params[:send_at].to_s).in_time_zone
  rescue ArgumentError
    render_error('Pick a date and time.', :unprocessable_entity)
    nil
  end

  def scheduled_flag(value)
    ActiveModel::Type::Boolean.new.cast(value) == true
  end

  def chat_phone(jids)
    jids.each { |jid| (phone = jid_phone(jid)) and return phone }
    nil
  end

  # An official number may write freely only within 24 hours of the customer's
  # last message (#cloud_window), so a later time could only fail.
  def window_problem(number, jids, phone, send_at)
    return unless number.cloud?

    chat = WhatsappMessage.where(instance: number.instance, from_me: false)
    chat = phone ? chat.where(remote_jid: jids).or(chat.where(phone: phone)) : chat.where(remote_jid: jids)
    last = chat.maximum(:sent_at)
    return if last && send_at < last + 24.hours

    'On an official number WhatsApp only allows messages within 24 hours of the customer’s last one. ' \
      "#{last && last > 24.hours.ago ? 'Pick an earlier time.' : 'Send an approved template instead.'}"
  end

  def scheduled_shapes(rows)
    names = User.where(id: rows.filter_map(&:created_by_id).uniq).to_h { |u| [u.id, user_label(u)] }
    labels = whatsapp_numbers.to_h { |n| [n.id, n.label] }
    cloud = whatsapp_numbers.select(&:cloud?).map(&:id)
    rows.map do |row|
      {
        id: row.id, status: row.status, text: row.body, send_at: row.send_at.iso8601, error: row.error,
        cancel_on_reply: row.cancel_on_reply, by: names[row.created_by_id], jid: row.jid, phone: row.phone,
        name: row.chat_name || (row.phone.present? ? "+#{row.phone}" : 'WhatsApp chat'), group: row.group?,
        number_id: row.whatsapp_number_id, number_label: labels[row.whatsapp_number_id], instance: row.instance,
        cloud: cloud.include?(row.whatsapp_number_id)
      }
    end
  end
end
