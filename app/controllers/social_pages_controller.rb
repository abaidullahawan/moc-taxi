# frozen_string_literal: true

# Settings → Social inbox (/settings/social-inbox): which of the company's
# Facebook Pages feed Inbox → Messenger and Inbox → Instagram (SocialPage).
#
#   GET    index        the connected Pages, and the Pages each connected
#                       Facebook login can add
#   GET    connect      Facebook Login with the inbox's permissions; Meta
#                       returns to LeadFlowsController#facebook_callback (the
#                       one registered redirect URI), which comes back here
#   POST   create       ?account_id&page_id: turn the inbox on for a Page
#                       (also re-reads its token and Instagram account)
#   PATCH  update/:id   ?enabled=true|false
#   POST   sync/:id     pulls recent history again (SocialSyncJob)
#   DELETE destroy/:id  removes the Page and its saved conversations
#
# Each change re-sets the Page's webhook fields through MetaPageSubscription,
# which keeps Lead Automations' 'leadgen' on the same Page.
class SocialPagesController < ApplicationController
  before_action :require_admin
  before_action :require_meta_config, only: %i[connect create]
  before_action :load_page, only: %i[update sync destroy]

  def index
    @configured = MetaGraph.configured?
    @pages = SocialPage.for_company(company_key).order(:page_name).to_a
    @accounts = FacebookAccount.for_company(company_key).order(:name).to_a
    @available = {}
    @account_errors = {}
    return unless @configured

    taken = SocialPage.where.not(company: company_key).pluck(:page_id).to_set
    @accounts.each do |account|
      next if account.needs_reconnect?

      @available[account.id] = MetaGraph.new(account.access_token).pages.map do |p|
        { id: p['id'], name: p['name'], picture: p.dig('picture', 'data', 'url'),
          can_message: Array(p['tasks']).intersect?(%w[MESSAGING MANAGE MODERATE]), taken: taken.include?(p['id']) }
      end
    rescue MetaGraph::Error => e
      @account_errors[account.id] = e.auth? ? 'This Facebook login has expired. Connect it again.' : e.message
    end
  end

  def connect
    state = SecureRandom.hex(16)
    session[:meta_oauth] = { 'state' => state, 'company' => company_key, 'return_to' => social_pages_path }
    redirect_to MetaGraph.oauth_url(redirect_uri: oauth_redirect_uri, state: state, purpose: :inbox), allow_other_host: true
  end

  def create
    account = FacebookAccount.for_company(company_key).find(params[:account_id])
    return back_with('That Facebook login has expired. Connect Facebook again.') if account.needs_reconnect?

    info = MetaGraph.new(account.access_token).page(params[:page_id])
    token = info['access_token']
    return back_with('That Page gave no access. You need to be an admin of it, with messaging allowed.') if token.blank?

    page = SocialPage.find_or_initialize_by(page_id: info['id'].to_s)
    if page.persisted? && page.company != company_key
      return back_with("#{info['name']} is already connected to another company’s inbox.")
    end

    ig = MetaGraph.new(token).page_instagram(info['id'])
    # Saved only if Meta accepts the webhook fields (it refuses 'messages'
    # without pages_messaging); the subscription reads the row in this
    # transaction, on the same connection.
    SocialPage.transaction do
      page.update!(company: company_key, facebook_account: account, page_name: info['name'],
                   page_picture_url: info.dig('picture', 'data', 'url'), page_access_token: token,
                   ig_user_id: ig&.dig('id'), ig_username: ig&.dig('username'),
                   ig_picture_url: ig&.dig('profile_picture_url'),
                   enabled: true, connected_by_id: current_user.id, last_error: nil)
      MetaPageSubscription.refresh(page.page_id, token)
    end
    SocialSyncJob.perform_later(page.id)
    note = ig ? " with Instagram @#{ig['username']}" : ' (no Instagram account is linked to this Page)'
    redirect_to social_pages_path, notice: "Inbox turned on for #{page.page_name}#{note}. Recent chats are being loaded."
  rescue MetaGraph::Error => e
    back_with("Facebook refused: #{e.message}")
  end

  def update
    SocialPage.transaction do
      @page.update!(enabled: ActiveModel::Type::Boolean.new.cast(params[:enabled]))
      MetaPageSubscription.refresh(@page.page_id, @page.page_access_token)
    end
    redirect_to social_pages_path, notice: "Inbox #{@page.enabled? ? 'turned on' : 'turned off'} for #{@page.page_name}."
  rescue MetaGraph::Error => e
    back_with("Nothing changed: Facebook refused the webhook change (#{e.message}).")
  end

  def sync
    SocialSyncJob.perform_later(@page.id)
    redirect_to social_pages_path, notice: "Loading recent chats for #{@page.page_name}…"
  end

  def destroy
    name = @page.page_name
    page_id = @page.page_id
    token = @page.page_access_token
    @page.destroy
    begin
      MetaPageSubscription.refresh(page_id, token)
    rescue MetaGraph::Error => e
      Rails.logger.warn("[SocialPages] unsubscribe #{page_id}: #{e.message}")
    end
    redirect_to social_pages_path, notice: "Removed #{name} and its saved chats from the inbox."
  end

  private

  def require_admin
    return if SocialInboxController.allowed?(current_user)

    redirect_to root_path, alert: 'Only an admin can manage the social inbox.'
  end

  def require_meta_config
    return if MetaGraph.configured?

    redirect_to social_pages_path, alert: 'Facebook is not set up on this server yet (META_APP_ID / META_APP_SECRET).'
  end

  def load_page
    @page = SocialPage.for_company(company_key).find(params[:id])
  end

  def company_key
    @company_key ||= ApplicationRecord.request_database_env.to_s
  end

  # The same redirect URI as Lead Automations: it is the one registered in
  # the Meta app, and its callback returns here (session 'return_to').
  def oauth_redirect_uri
    ENV['META_OAUTH_REDIRECT_URL'].presence || facebook_callback_lead_flows_url
  end

  def back_with(message)
    redirect_to social_pages_path, alert: message
  end
end
