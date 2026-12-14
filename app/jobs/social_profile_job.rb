# frozen_string_literal: true

# Fetches a Messenger / Instagram person's name and picture once, after their
# first message (SocialInbox). Messenger names need Meta's "Business Asset
# User Profile Access"; without it the Conversations API's participant name
# is the fallback. Central database only.
class SocialProfileJob < ApplicationJob
  queue_as :default

  def perform(conversation_id)
    conversation = SocialConversation.find_by(id: conversation_id)
    return unless conversation

    page = conversation.page
    return if page.nil? || page.page_access_token.blank?

    graph = page.graph
    found = graph.profile(conversation.customer_id, conversation.channel)
    name = found['name'].presence || [found['first_name'], found['last_name']].compact.join(' ').presence
    if name.nil? && found['username'].blank?
      person = participant(graph, page, conversation)
      name = person&.dig('name')
      found['username'] ||= person&.dig('username')
    end

    conversation.update_columns(
      name: name || conversation.name, username: found['username'].presence || conversation.username,
      picture_url: found['profile_pic'].presence || conversation.picture_url, profile_checked_at: Time.current
    )
    SocialLive.broadcast(conversation.company, type: 'conversation', conversation: conversation.as_row)
  rescue MetaGraph::Error => e
    # A dead token: the Settings page asks for a reconnect; no retry.
    conversation&.page&.update_columns(last_error: e.message.first(500)) if e.auth?
    conversation&.update_columns(profile_checked_at: Time.current)
  end

  private

  def participant(graph, page, conversation)
    thread = graph.conversations(page.page_id, platform: conversation.channel, limit: 1,
                                               user_id: conversation.customer_id).first
    Array(thread&.dig('participants', 'data')).find { |p| p['id'].to_s == conversation.customer_id }
  rescue MetaGraph::Error
    nil
  end
end
