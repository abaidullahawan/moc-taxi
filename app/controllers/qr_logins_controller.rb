# frozen_string_literal: true

# The pages of "Sign in with QR" (the public JSON endpoints are
# QrLogin::TicketsController):
#
#   approval / approve / deny  - a phone approving a sign-in code (Flow 1)
#   scanner / code             - the in-app "Approve a device" camera, plus a
#                                typed-code fallback
#   link / create_link         - a signed-in device showing an approved code
#                                (Flow 2)
#   link_confirm               - the phone's "Sign in as <Name>?" page
#
# All render through layouts/devise.html.erb: Tailwind, no Bootstrap shell, and
# readable on a phone, which is where most of them are opened.
class QrLoginsController < ApplicationController
  layout 'devise'

  # approval decides for itself what a signed-out visitor sees (see #approval);
  # approve/deny answer "unauthorized" instead of Devise's redirect; the link
  # confirmation is for a phone that is signed out by definition.
  skip_before_action :authenticate_user!, only: %i[approval approve deny link_confirm]

  before_action :no_store
  before_action :find_scan_ticket, only: %i[approval approve deny]
  before_action :require_user_for_decision, only: %i[approve deny]

  # GET /qr-login/a/:token  (QR link)   GET /qr-login/c/:code  (typed code)
  def approval
    unless user_signed_in?
      # A typed code only ever comes from inside the signed-in app.
      return authenticate_user! if params[:code].present?

      # Sign-in brings the user back here (after_sign_in_path_for). The page
      # first re-checks the session from the browser before asking for that.
      store_location_for(:user, request.fullpath)
      @needs_session = true
      return render :approval
    end

    return render :approval unless @ticket

    @state = @ticket.state
    locate_requester if @state == 'pending'
    render :approval
  end

  # POST /qr-login/a/:token/approve   POST /qr-login/c/:code/approve
  def approve
    decide(:approve!, :approved)
  end

  # POST /qr-login/a/:token/deny      POST /qr-login/c/:code/deny
  def deny
    decide(:deny!, :denied)
  end

  # GET /qr-login/scan
  def scanner; end

  # GET /qr-login/code?c=ABCD-EFGH  (the scanner's "enter the code" form)
  def code
    unless QrLogin::RateLimiter.allow?(:lookup, "user-#{current_user.id}")
      return redirect_to qr_login_scanner_path(error: 'rate_limited')
    end

    ticket = QrLoginTicket.find_by_short_code(params[:c])
    return redirect_to qr_login_scanner_path(error: 'not_found') unless ticket

    redirect_to qr_login_code_approval_path(code: ticket.short_code)
  end

  # GET /qr-login/link
  def link; end

  # POST /qr-login/link  (JSON; the link page calls it again on every expiry)
  def create_link
    unless QrLogin::RateLimiter.allow?(:create, "user-#{current_user.id}")
      return render json: { error: 'rate_limited' }, status: :too_many_requests
    end

    ticket, token = QrLoginTicket.issue_link!(current_user, ip: client_ip, user_agent: request.user_agent)
    url = qr_login_link_confirm_url(token: token)
    render status: :created, json: {
      token: token,
      status: ticket.status,
      expires_in: ticket.seconds_left,
      qr_svg: QrLogin::QrCode.svg(url)
    }
  end

  # GET /qr-login/l/:token
  def link_confirm
    @ticket = QrLoginTicket.find_by_token(params[:token])
    @ticket = nil unless @ticket&.link?
    @state = @ticket&.state
    @error = params[:error].presence_in(QrLogin::TicketsController::ERROR_STATUS.keys.map(&:to_s))
  end

  private

  def find_scan_ticket
    @ticket = if params[:code].present?
                QrLoginTicket.find_by_short_code(params[:code])
              else
                QrLoginTicket.find_by_token(params[:token])
              end
    @ticket = nil unless @ticket&.scan?
  end

  def require_user_for_decision
    return if user_signed_in?

    respond_to do |format|
      format.html do
        store_location_for(:user, approval_path)
        redirect_to new_user_session_path
      end
      format.any { render json: { error: 'unauthorized' }, status: :unauthorized }
    end
  end

  def decide(transition, event)
    return decision_failed(:not_found) unless @ticket

    ip = client_ip
    ua = request.user_agent
    unless @ticket.public_send(transition, current_user, ip: ip, user_agent: ua)
      @ticket.reload
      return decision_failed(@ticket.state == 'expired' ? :expired : :conflict)
    end

    QrLogin::Audit.record(event, @ticket, current_user, ip: ip, user_agent: ua)
    respond_to do |format|
      format.html { redirect_to approval_path }
      format.any { render json: { status: @ticket.status } }
    end
  end

  def decision_failed(reason)
    respond_to do |format|
      format.html { redirect_to approval_path }
      format.any { render json: { error: reason.to_s }, status: QrLogin::TicketsController::ERROR_STATUS.fetch(reason) }
    end
  end

  # Back to the page this code was opened from, by the same key.
  def approval_path
    if params[:code].present?
      qr_login_code_approval_path(code: params[:code])
    else
      qr_login_approval_path(token: params[:token])
    end
  end

  # "Lahore, Pakistan" for the device details, looked up once and kept on the
  # ticket. Capped at 2.5s so a slow geo service cannot hold up the page; on
  # any failure the screen just shows the IP.
  def locate_requester
    return if @ticket.requester_location.present?

    ip = @ticket.requester_ip.to_s
    location =
      if QrLogin::ClientIp.private?(ip)
        'Local network'
      else
        result = Timeout.timeout(2.5) { Geocoder.search(ip).first }
        [result&.city, result&.country].compact_blank.join(', ').presence
      end
    @ticket.update_column(:requester_location, location) if location
  rescue StandardError => e
    Rails.logger.info("QrLogin location lookup failed for ticket #{@ticket.id}: #{e.class}")
  end

  def client_ip
    @client_ip ||= QrLogin::ClientIp.for(request)
  end

  def no_store
    response.headers['Cache-Control'] = 'no-store'
  end
end
