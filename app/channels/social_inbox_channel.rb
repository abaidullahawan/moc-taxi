# frozen_string_literal: true

# Inbox → Messenger / Instagram's live stream (SocialLive). Subscribed with
# the signed ticket SocialInboxController#conversations hands the page; it
# names the company, so a page only ever hears its own company's chats. No
# database access here (see WhatsappLive).
class SocialInboxChannel < ApplicationCable::Channel
  def subscribed
    stream = SocialLive.stream_for_ticket(params[:ticket])
    return reject unless stream

    stream_from stream
  end
end
