# frozen_string_literal: true

# The WhatsApp chat dock's live stream (WhatsappLive). Subscribed with the
# signed ticket WhatsappChatsController#index hands the dock; the ticket
# names the company's Evolution instance (and, for a lead-only dock, the one
# number), so a dock only ever hears its own company, or its own lead's chat. No database access here (see WhatsappLive).
class WhatsappChatChannel < ApplicationCable::Channel
  def subscribed
    stream = WhatsappLive.stream_for_ticket(params[:ticket])
    return reject unless stream

    stream_from stream
  end
end
