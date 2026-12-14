# frozen_string_literal: true

# Pulls a Page's recent Messenger / Instagram history into the inbox
# (SocialInbox.sync_page): when the inbox is turned on for the Page, and from
# Settings → Social inbox's "Sync now". Central database only.
class SocialSyncJob < ApplicationJob
  queue_as :default

  def perform(social_page_id)
    page = SocialPage.find_by(id: social_page_id)
    return unless page&.enabled? && page.page_access_token.present?

    counts = SocialInbox.sync_page(page)
    Rails.logger.info("[SocialInbox] synced page #{page.page_id}: #{counts.inspect}")
    SocialLive.broadcast(page.company, type: 'synced', page_id: page.id)
  rescue MetaGraph::Error => e
    page&.update_columns(last_error: e.message.first(500))
    raise if e.transient?
  end
end
