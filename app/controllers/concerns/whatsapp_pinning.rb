# frozen_string_literal: true

# Pins in the WhatsApp dock (WhatsappPin), shared by everyone who sees the
# number and kept until someone unpins:
#
#   POST pin?jid=[&alt[]=]          { pinned: }: the chat, at the top of the
#                                   list. JSON { pinned: unix time or null }.
#                                   The whole inbox only.
#   POST pin/message?jid=[&alt[]=]  { id:, pinned:, text:, author:, from_me:,
#                                   ts: }: a message, at the top of its chat, for
#                                   whoever may read the chat. JSON { pins: [...] }
#
# Other open docks hear of it at once (type 'pinned_chat' / 'pinned_messages'
# on WhatsappLive's streams).
module WhatsappPinning
  extend ActiveSupport::Concern

  # Wider than MESSAGE_ID: an official number's ids are base64 (wamid.…==).
  PINNED_ID = %r{\A[\w.:=+/-]{4,128}\z}

  def pin
    return render_error('Only the whole inbox can pin chats.', :forbidden) unless inbox_user?

    at = WhatsappPin.set_chat!(dock_number, @jids, pinned: pin_wanted?, by: current_user)
    tell_docks(type: 'pinned_chat', pinned: at)
    render json: { pinned: at }
  rescue WhatsappPin::Full
    render_error("Up to #{WhatsappPin::MAX_CHATS} chats can be pinned. Unpin one first.", :unprocessable_entity)
  end

  def pin_message
    id = params[:id].to_s
    return render_error('That message was not found.', :unprocessable_entity) unless id.match?(PINNED_ID)

    if pin_wanted?
      WhatsappPin.add_message!(dock_number, @jids, id, by: current_user, **pinned_text(id))
    elsif message_pins.any? { |m| m[:id] == id } # one of this chat, which the user was let into
      WhatsappPin.remove_message!(dock_number.instance, id)
    end
    pins = message_pins
    tell_docks(type: 'pinned_messages', pins: pins)
    render json: { pins: pins }
  rescue WhatsappPin::Full
    render_error("Up to #{WhatsappPin::MAX_MESSAGES} messages can be pinned in a chat. Unpin one first.", :unprocessable_entity)
  end

  private

  def pin_wanted?
    ActiveModel::Type::Boolean.new.cast(params[:pinned]) != false
  end

  def message_pins(jids = @jids)
    WhatsappPin.messages_of(dock_number.instance, jids)
  end

  # A message deleted for everyone is no longer pinned.
  def unpin_deleted(id, jid)
    return unless WhatsappPin.remove_message!(dock_number.instance, id)

    tell_docks(jids: [jid], type: 'pinned_messages', pins: message_pins([jid]))
  end

  # What the banner says: the app's own copy of the message, else (a photo in
  # a group, say, which it keeps no copy of) what the dock shows.
  def pinned_text(id)
    copies = [WhatsappMessage, (WhatsappGroupMessage if WhatsappGroupMessage.table_exists?)].compact
    copy = copies.lazy.filter_map { |c| c.find_by(instance: dock_number.instance, message_id: id) }.first
    ts = params[:ts].to_i
    { body: copy&.body.presence || params[:text], author: params[:author],
      from_me: copy ? copy.from_me : params[:from_me].to_s == 'true',
      sent_at: copy&.sent_at || (Time.zone.at(ts) if ts.positive?) }
  end

  # Never fails the pin: a dock that does not hear of it has it on its next load.
  def tell_docks(jids: @jids, **event)
    phone = jids.filter_map { |jid| jid_phone(jid) }.first
    WhatsappLive.announce(dock_number.instance, { jids: jids, phone: phone, **event })
  rescue StandardError => e
    Rails.logger.warn("[WhatsappPinning] docks not told: #{e.class}: #{e.message}")
  end
end
