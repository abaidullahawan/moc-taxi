# frozen_string_literal: true

# Inbox → Messenger and Inbox → Instagram (SocialInbox): the company's
# Facebook Page chats and Instagram direct messages, on one page per channel.
#
#   GET  inbox/messenger | inbox/instagram   HTML, the two-pane page
#   GET  social-inbox/conversations          JSON { live:, pages:, conversations: [...] } for ?channel=
#   GET  social-inbox/conversations/:id/messages   JSON { conversation:, messages: [...] }, oldest first
#   POST social-inbox/conversations/:id/messages   sends params[:text]; JSON { message:, conversation: }
#   POST social-inbox/conversations/:id/read       clears the unread count
#
# Only for those who manage the company (.allowed?). Pages are connected in
# Settings → Social inbox (SocialPagesController).
class SocialInboxController < ApplicationController
  before_action :require_inbox_user
  before_action :load_conversation, only: %i[messages create read]

  LIST_LIMIT = 300
  MESSAGES = 100

  # Channels whose page shows a "Coming soon" card instead of the chats, for
  # every user. Instagram also has no sidebar entry (_v2_sidebar) until Meta
  # approves its permissions; empty this list and put the entry back then.
  COMING_SOON = %w[instagram].freeze

  def self.allowed?(user)
    user.present? && (user.super_admin? || user.admin? || user.developer?)
  end

  def show
    @channel = channel_param
    return render(:coming_soon) if COMING_SOON.include?(@channel)

    @open_id = params[:c].to_i.nonzero?
  end

  def conversations
    channel = channel_param
    pages = SocialPage.for_company(company_key).order(:page_name).to_a
    list = SocialConversation.for_company(company_key).where(channel: channel, social_page_id: pages.select(&:enabled?).map(&:id))
                             .where.not(last_message_at: nil).includes(:page)
                             .order(last_message_at: :desc).limit(LIST_LIMIT)
    render json: {
      live: { url: ActionCable.server.config.mount_path || '/cable', ticket: SocialLive.ticket(company_key) },
      pages: pages.map { |p| page_payload(p, channel) },
      conversations: list.map(&:as_row)
    }
  end

  def messages
    rows = @conversation.messages.order(sent_at: :desc, id: :desc).limit(MESSAGES).to_a.reverse
    names = SocialInbox.sent_by_names(rows.map(&:sent_by_user_id))
    render json: { conversation: @conversation.as_row, messages: rows.map { |m| m.as_message(names) } }
  end

  def create
    message = SocialInbox.send_text(@conversation, params[:text], user: current_user)
    render json: { message: message, conversation: @conversation.reload.as_row }
  rescue SocialInbox::Error => e
    render_error(e.message, :unprocessable_entity)
  rescue MetaGraph::Error => e
    render_error(meta_error(e), :unprocessable_entity)
  end

  def read
    @conversation.update_columns(unread_count: 0) if @conversation.unread_count.positive?
    head :no_content
  end

  private

  def require_inbox_user
    return if self.class.allowed?(current_user)

    respond_to do |format|
      format.json { render_error('Only an admin can open the Messenger and Instagram inbox.', :forbidden) }
      format.html { redirect_to root_path, alert: 'Only an admin can open the Messenger and Instagram inbox.' }
    end
  end

  def load_conversation
    @conversation = SocialConversation.for_company(company_key).includes(:page).find_by(id: params[:id])
    render_error('That conversation is not in this company’s inbox.', :not_found) unless @conversation
  end

  def channel_param
    SocialConversation::CHANNELS.include?(params[:channel]) ? params[:channel] : 'messenger'
  end

  # The tenant this request is on: its database.yml key, as LeadFlowsController.
  def company_key
    @company_key ||= ApplicationRecord.request_database_env.to_s
  end

  def page_payload(page, channel)
    { id: page.id, name: page.page_name, picture: page.page_picture_url, enabled: page.enabled?,
      ig_username: page.ig_username, carries: page.channels.include?(channel), error: page.last_error }
  end

  # Meta's usual refusals, in words the user can act on.
  def meta_error(error)
    case error.code.to_i
    when 10, 200, 230
      "Meta refused the message: #{error.message} (the app may still need Meta’s approval for messaging)."
    when 551
      'This person is not available to receive messages right now.'
    else
      error.auth? ? 'The Page’s connection to Facebook has expired. Reconnect it in Settings → Social inbox.' : error.message
    end
  end

  def render_error(message, status)
    render json: { error: message }, status: status
  end
end
