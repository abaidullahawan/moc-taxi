# Browser push notifications for the signed-in user (PushSubscription,
# WebPushNotifier). The browser side is in layouts/shared/_pwa_head: the
# profile menu's "Turn on notifications" subscribes, and every page load
# re-syncs a subscribed browser so it follows whoever is signed in on it.
class PushSubscriptionsController < ApplicationController
  # create/destroy/test touch only the central DB. The rest of the chain -- the
  # tenant switch, the navbar's balances and follow-up counts -- is ~90ms of
  # queries for nothing they use (as in ExportsController).
  skip_before_action :set_paper_trail_whodunnit, :set_company_type, :set_pos_setting, :default_accees,
                     :get_request_referrer, :set_current_user, :check_subscription, except: :open_lead
  skip_after_action :set_request_referrer, except: :open_lead

  # POST /push_subscription  { endpoint, keys: { p256dh, auth } }
  def create
    sub = PushSubscription.register(
      current_user,
      endpoint: params[:endpoint],
      p256dh: params.dig(:keys, :p256dh),
      auth: params.dig(:keys, :auth),
      user_agent: request.user_agent
    )
    if sub.persisted?
      render json: { status: 'ok' }
    else
      render json: { status: 'error', message: sub.errors.full_messages.to_sentence }, status: :unprocessable_entity
    end
  end

  # DELETE /push_subscription  { endpoint }
  # Only the caller's own row: an endpoint is not a secret worth trusting alone.
  def destroy
    PushSubscription.where(user_id: current_user.id, endpoint_digest: PushSubscription.digest(params[:endpoint])).delete_all
    head :no_content
  end

  # POST /push_subscription/test -- the confirmation shown right after turning
  # notifications on, so the user sees one arrive.
  def send_test
    sent = WebPushNotifier.deliver(
      current_user.id,
      title: 'Notifications are on',
      body: "You'll be notified here when a lead is assigned to you.",
      url: root_path,
      tag: 'push-test'
    )
    render json: { status: sent.positive? ? 'ok' : 'error', sent: sent }
  end

  # GET /push/lead?tenant=<company>&id=<lead id>
  #
  # Lead ids are per company, and the company a request opens is the user's
  # current one, not the one the notification came from. Opening /leads/5
  # blindly would show a different company's lead 5, so the notification's
  # company is checked against the one this request is on first.
  def open_lead
    tenant = params[:tenant].to_s
    unless current_tenant?(tenant)
      company = tenant.match?(/\A\w+\z/) ? " (#{tenant.titleize})" : ''
      redirect_to root_path, alert: "That lead belongs to another company#{company}. Switch company from your profile menu to open it."
      return
    end

    if params[:id].present?
      lead = Lead.find_by(id: params[:id])
      return redirect_to(leads_index_path, alert: 'That lead no longer exists.') unless lead

      redirect_to lead_show_path(lead)
    else
      redirect_to leads_index_path
    end
  end

  private

  def current_tenant?(tenant)
    return false unless tenant.match?(/\A\w+\z/)

    config = Rails.configuration.database_configuration["#{Rails.env}_#{tenant}"]
    config.present? && config['database'] == ApplicationRecord.connection_db_config.database
  end

  def lead_show_path(lead)
    send("v2_#{@pos_setting_sys_type_downcase}_lead_path", lead)
  end

  def leads_index_path
    send("v2_#{@pos_setting_sys_type_downcase}_leads_path")
  end
end
