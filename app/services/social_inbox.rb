# frozen_string_literal: true

# Inbox → Messenger / Instagram: a company's Facebook Page chats and its
# Instagram account's direct messages, through Meta's official APIs.
#
#   Meta ──webhook──▶ FacebookLeadsEndpoint ──▶ .capture ─▶ SocialMessage / SocialConversation
#                       (object page | instagram)       ├─ SocialLive.broadcast ─▶ open inbox pages
#                                                       └─ SocialProfileJob (name + picture, once)
#   Inbox page ──▶ SocialInboxController ──▶ .send_text ─▶ Graph /{page}/messages
#   Settings  ──▶ SocialSyncJob ──▶ .sync_page (recent history from the Conversations API)
#
# Meta allows one webhook URL per object type per app, and the Page object's
# URL is already Lead Automations' (/webhooks/facebook-leads), so Messenger
# events arrive there, in entry[].messaging[] rather than entry[].changes[].
# Instagram's object is pointed at the same URL.
#
# Everything here is on the central database (SocialRecord): no tenant switch.
module SocialInbox
  module_function

  ATTACHMENT_LABELS = {
    'image' => '📷 Photo', 'video' => '🎥 Video', 'audio' => '🎤 Voice message', 'file' => '📄 File',
    'location' => '📍 Location', 'share' => '🔗 Shared post', 'story_mention' => '📣 Mentioned you in a story',
    'ig_reel' => '🎬 Reel', 'reel' => '🎬 Reel', 'template' => '🗂 Message', 'fallback' => '🔗 Link'
  }.freeze
  MAX_TEXT = 2000 # Messenger's own limit for a text message
  SYNC_CONVERSATIONS = 30
  SYNC_MESSAGES = 30

  class Error < StandardError; end

  # --- Webhook ----------------------------------------------------------------

  # Every messaging event in one webhook body. Returns how many were handled.
  # Unknown Pages / Instagram accounts (another app's, or switched off) are
  # ignored.
  def capture(body)
    object = body['object'].to_s
    return 0 unless %w[page instagram].include?(object)

    channel = object == 'instagram' ? 'instagram' : 'messenger'
    Array(body['entry']).sum do |entry|
      events = Array(entry['messaging'])
      next 0 if events.empty?

      page = SocialPage.for_event(object, entry['id'])
      next 0 unless page

      events.count { |event| event.is_a?(Hash) && handle(page, channel, event) }
    end
  end

  def handle(page, channel, event)
    own = page.own_id(channel).to_s
    sender = event.dig('sender', 'id').to_s
    recipient = event.dig('recipient', 'id').to_s
    time = event_time(event['timestamp'])

    if (message = event['message']).is_a?(Hash)
      return false if message['is_deleted']

      from_me = message['is_echo'] == true || sender == own
      text = message['text'].presence || ('(This message type is not supported here)' if message['is_unsupported'])
      receive(page, channel, from_me ? recipient : sender,
              mid: message['mid'], from_me: from_me, text: text,
              attachments: webhook_attachments(message['attachments']), at: time)
    elsif (postback = event['postback']).is_a?(Hash)
      # A tap on a button the Page sent: shown as what the person chose.
      receive(page, channel, sender, mid: postback['mid'].presence || "postback-#{sender}-#{event['timestamp']}",
                                     from_me: false, text: postback['title'].presence || postback['payload'], at: time)
    elsif (delivery = event['delivery']).is_a?(Hash)
      tick(page, channel, sender, 'delivered', watermark: delivery['watermark'], mids: delivery['mids'])
    elsif (read = event['read']).is_a?(Hash)
      tick(page, channel, sender, 'read', watermark: read['watermark'], mids: Array(read['mid']).presence)
    else
      false
    end
  end

  # Saves one message and moves its conversation along. Returns true when it
  # was new.
  def receive(page, channel, customer_id, mid:, from_me:, text:, at:, attachments: [], sent_by: nil)
    return false if customer_id.blank? || mid.blank?

    conversation = conversation_for(page, channel, customer_id)
    row = message_row(conversation, mid: mid, from_me: from_me, text: text, attachments: attachments,
                                    at: at, sent_by: sent_by)
    fresh = SocialMessage.store(row).any?
    if fresh
      advance(conversation, at: at, from_me: from_me, text: preview(text, attachments))
      SocialProfileJob.perform_later(conversation.id) if conversation.profile_checked_at.nil?
    end
    message = SocialMessage.find_by(mid: row[:mid])
    SocialLive.broadcast(page.company, type: 'message', conversation: conversation.reload.as_row,
                                       message: message&.as_message(sent_by_names([message&.sent_by_user_id])))
    fresh
  end

  def tick(page, channel, customer_id, status, watermark: nil, mids: nil)
    conversation = SocialConversation.find_by(social_page_id: page.id, channel: channel, customer_id: customer_id.to_s)
    return false unless conversation

    upto = watermark.present? ? event_time(watermark) : nil
    if mids.present? && upto.nil?
      # Instagram's read names the last message seen: everything before it too.
      seen = SocialMessage.where(social_conversation_id: conversation.id, mid: mids).maximum(:sent_at)
      upto = seen
    end
    changed = SocialMessage.mark(conversation.id, status, upto: upto, mids: (mids if upto.nil?))
    SocialLive.broadcast(page.company, type: 'status', conversation_id: conversation.id, status: status) if changed.positive?
    true
  end

  # --- Sending ----------------------------------------------------------------

  # Sends text from the Page to the conversation's person, by user (a User).
  # Inside 24 hours a normal reply; up to 7 days with the HUMAN_AGENT tag.
  # Returns the saved message as the inbox shows it. Raises Error /
  # MetaGraph::Error.
  def send_text(conversation, text, user:)
    text = text.to_s.strip
    raise Error, 'Type a message first.' if text.empty?
    raise Error, "Messages are limited to #{MAX_TEXT} characters." if text.length > MAX_TEXT

    tag = case conversation.reply_window
          when :open then nil
          when :human_agent then 'HUMAN_AGENT'
          else
            raise Error, 'Meta only allows replies within 7 days of the customer’s last message. ' \
                         'Wait for them to message again.'
          end

    page = conversation.page
    mid = page.graph.send_text(page.page_id, conversation.customer_id, text, tag: tag)
    raise Error, 'Facebook did not confirm the message.' if mid.blank?

    receive(page, conversation.channel, conversation.customer_id,
            mid: mid, from_me: true, text: text, at: Time.current, sent_by: user.id)
    SocialMessage.find_by!(mid: mid).as_message(user.id => user.name)
  end

  # --- History ----------------------------------------------------------------

  # Pulls the Page's latest conversations and their latest messages on each of
  # its channels (Messenger; Instagram when linked). Returns { channel => count }.
  def sync_page(page, conversations: SYNC_CONVERSATIONS, per: SYNC_MESSAGES)
    graph = page.graph
    page.channels.index_with do |channel|
      own = page.own_id(channel).to_s
      graph.conversations(page.page_id, platform: channel, limit: conversations).count do |thread|
        person = Array(thread.dig('participants', 'data')).find { |p| !own_participant?(page, channel, p, own) }
        next false unless person && person['id'].present?

        conversation = conversation_for(page, channel, person['id'])
        conversation.update_columns(name: person['name']) if conversation.name.blank? && person['name'].present?
        conversation.update_columns(username: person['username']) if conversation.username.blank? && person['username'].present?

        rows = graph.conversation_messages(thread['id'], limit: per).filter_map do |m|
          next if m['id'].blank? || m['created_time'].blank?

          message_row(conversation, mid: m['id'], from_me: own_participant?(page, channel, m['from'] || {}, own),
                                    text: m['message'], attachments: graph_attachments(m['attachments']),
                                    at: Time.zone.parse(m['created_time']))
        end
        SocialMessage.store(rows)
        summarize(conversation)
        SocialProfileJob.perform_later(conversation.id) if conversation.profile_checked_at.nil?
        true
      end
    end.tap { page.update_columns(synced_at: Time.current, last_error: nil) }
  end

  # --- Shared -----------------------------------------------------------------

  def conversation_for(page, channel, customer_id)
    SocialConversation.create_or_find_by!(social_page_id: page.id, channel: channel, customer_id: customer_id.to_s) do |c|
      c.company = page.company
    end
  end

  def message_row(conversation, mid:, from_me:, text:, at:, attachments: [], sent_by: nil)
    {
      company: conversation.company, social_conversation_id: conversation.id, mid: mid.to_s.first(191),
      from_me: from_me, body: text.to_s.first(20_000).presence,
      attachments: (attachments.to_json if attachments.present?),
      status: (from_me ? 'sent' : nil), sent_by_user_id: (sent_by if from_me), sent_at: at || Time.current
    }
  end

  # A new message moves the conversation to the top (only if it is the
  # newest), counts as unread when it is theirs, and opens the reply window.
  def advance(conversation, at:, from_me:, text:)
    now = Time.current
    SocialConversation.where(id: conversation.id)
                      .where('last_message_at IS NULL OR last_message_at <= ?', at)
                      .update_all(last_message_at: at, last_text: text.to_s.first(255), last_from_me: from_me, updated_at: now)
    return if from_me

    SocialConversation.where(id: conversation.id).update_all(
      ['unread_count = unread_count + 1, last_inbound_at = GREATEST(COALESCE(last_inbound_at, ?), ?), updated_at = ?', at, at, now]
    )
  end

  # The list fields from the saved messages (after a history sync).
  def summarize(conversation)
    last = conversation.messages.order(sent_at: :desc).first
    return unless last

    inbound = conversation.messages.where(from_me: false).maximum(:sent_at)
    conversation.update_columns(
      last_message_at: last.sent_at, last_from_me: last.from_me,
      last_text: preview(last.body, last.attachment_list).to_s.first(255),
      last_inbound_at: [conversation.last_inbound_at, inbound].compact.max
    )
  end

  def preview(text, attachments)
    return text if text.present?

    first = Array(attachments).first
    first ? ATTACHMENT_LABELS.fetch((first[:type] || first['type']).to_s, '📎 Attachment') : ''
  end

  def webhook_attachments(list)
    Array(list).filter_map do |a|
      next unless a.is_a?(Hash)

      payload = a['payload'].is_a?(Hash) ? a['payload'] : {}
      { type: a['type'].to_s, url: payload['url'].presence, name: payload['title'].presence }.compact
    end
  end

  def graph_attachments(data)
    Array(data.is_a?(Hash) ? data['data'] : data).filter_map do |a|
      next unless a.is_a?(Hash)

      mime = a['mime_type'].to_s
      url = a.dig('image_data', 'url') || a.dig('video_data', 'url') || a['file_url']
      type = if a['image_data'] || mime.start_with?('image/') then 'image'
             elsif a['video_data'] || mime.start_with?('video/') then 'video'
             elsif mime.start_with?('audio/') then 'audio'
             else 'file'
             end
      { type: type, url: url, name: a['name'].presence }.compact
    end
  end

  # Is participant (a { id:, name: / username: } hash) the business side?
  def own_participant?(page, channel, participant, own)
    return true if participant['id'].to_s == own

    channel == 'instagram' && page.ig_username.present? && participant['username'].to_s.casecmp?(page.ig_username)
  end

  # Meta's timestamps are milliseconds.
  def event_time(value)
    ms = value.to_i
    ms.positive? ? Time.zone.at(ms / 1000.0) : Time.current
  end

  # { user id => name } for the "sent by" line. Users live on the central
  # database, so this is safe on the webhook path.
  def sent_by_names(ids)
    ids = Array(ids).compact.uniq
    ids.empty? ? {} : User.where(id: ids).pluck(:id, :name).to_h
  end
end
