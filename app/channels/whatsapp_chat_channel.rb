# frozen_string_literal: true

# The WhatsApp chat dock's live stream (WhatsappLive). Subscribed with the
# signed ticket WhatsappChatsController#index hands the dock; the ticket
# names the company's Evolution instance (and, for a lead-only dock, the one
# number), so a dock only ever hears its own company, or its own lead's chat. No database access here (see WhatsappLive).
class WhatsappChatChannel < ApplicationCable::Channel
  # An "All numbers" ticket hears each of its numbers' streams.
  def subscribed
    streams = WhatsappLive.streams_for_ticket(params[:ticket])
    return reject if streams.empty?

    streams.each { |stream| stream_from stream }
  end
end
