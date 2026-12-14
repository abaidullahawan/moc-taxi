# frozen_string_literal: true

module QrLogin
  # The public half of "Sign in with QR": issuing a scan ticket, polling its
  # state, and claiming it for a fresh session. The signed-in half (approving,
  # Link a device, the scanner) is QrLoginsController.
  #
  # ActionController::Base, not ApplicationController, on purpose: the sign-in
  # page polls #show every two seconds, and ApplicationController's filters run
  # a dozen tenant queries per request (set_company_type alone sums every
  # account). None of these actions needs a tenant until a claim succeeds, and
  # #claim switches to the user's tenant itself at that point.
  class TicketsController < ActionController::Base
    protect_from_forgery with: :exception

    before_action :no_store
    before_action -> { throttle!(:create) }, only: :create
    before_action -> { throttle!(:status) }, only: %i[show session_check]
    before_action -> { throttle!(:claim) }, only: :claim
    before_action :find_ticket, only: %i[show claim]

    ERROR_STATUS = {
      not_found: :not_found,           # 404
      not_ready: :too_early,           # 425
      conflict: :conflict,             # 409
      expired: :gone,                  # 410
      denied: :forbidden,              # 403
      forbidden: :forbidden,           # 403
      account_unavailable: :forbidden, # 403
      rate_limited: :too_many_requests # 429
    }.freeze

    # POST /qr-login/tickets
    def create
      ticket, token, secret = QrLoginTicket.issue_scan!(ip: client_ip, user_agent: request.user_agent)
      url = qr_login_approval_url(token: token)

      render status: :created, json: {
        token: token,
        secret: secret,
        status: ticket.status,
        expires_in: ticket.seconds_left,
        short_code: ticket.short_code.scan(/.{4}/).join('-'),
        approve_url: url,
        qr_svg: QrLogin::QrCode.svg(url)
      }
    end

    # GET /qr-login/tickets/:token
    # Only the coarse state, never who approved it: nothing about the user
    # leaves the server until the ticket is claimed.
    def show
      render json: { status: @ticket.state, expires_in: @ticket.seconds_left }
    end

    # POST /qr-login/tickets/:token/claim  (scan: JSON, from the sign-in page)
    # POST /qr-login/l/:token              (link: HTML form, from the phone)
    def claim
      ip = client_ip
      ua = request.user_agent

      # The secret proves this is the device that asked for the code; the token
      # alone was on screen for anyone to photograph. Checked before anything
      # else so a stranger learns nothing more than the status endpoint says.
      return claim_failed(:forbidden) if @ticket.scan? && !@ticket.secret_matches?(params[:secret])

      if @ticket.state == 'approved'
        reason = sign_in_block(@ticket.user)
        return claim_failed(reason) if reason
      end

      result = @ticket.claim!(secret: params[:secret], ip: ip, user_agent: ua)
      return claim_failed(result) unless result == :ok

      user = @ticket.user
      # Whoever was signed in on this device before steps aside; the new
      # session is created here and nothing is copied from the approving one.
      sign_out(:user) if user_signed_in?
      sign_in(:user, user)
      QrLogin::Audit.record(:login, @ticket, user, ip: ip, user_agent: ua)

      respond_to do |format|
        format.json { render json: { status: 'used', redirect: dashboard_index_path } }
        format.html { redirect_to dashboard_index_path }
      end
    end

    # GET /qr-login/session
    # The approval page asks this when the server rendered it signed out: some
    # phone camera apps open links in a context whose first request carries no
    # cookies, and a fetch from the page itself can still find the session.
    def session_check
      render json: { signed_in: user_signed_in? }
    end

    private

    def find_ticket
      @ticket = QrLoginTicket.find_by_token(params[:token])
      claim_failed(:not_found) unless @ticket
    end

    # Archived users are already gone (User is paranoid, so ticket.user is
    # nil), but a Devise-inactive account or a lapsed subscription is checked
    # here, before a session exists, rather than on the next request.
    def sign_in_block(user)
      return :account_unavailable if user.nil? || !user.active_for_authentication?

      # The same tenant ApplicationController#set_company_type would pick for
      # this user, so the subscription check and the audit write below land in
      # the user's own company.
      company = user.superAdmin&.company_type
      RequestStore.store[:company_type] = company if company.present?
      ApplicationRecord.set_connection

      :account_unavailable if SubscriptionGate.block_reason(user, PosSetting.last)
    end

    def claim_failed(reason)
      respond_to do |format|
        format.html do
          token = params[:token].to_s
          if token.match?(QrLoginTicket::TOKEN_FORMAT)
            redirect_to qr_login_link_confirm_path(token: token, error: reason)
          else
            redirect_to new_user_session_path
          end
        end
        format.any { render json: { error: reason.to_s }, status: ERROR_STATUS.fetch(reason) }
      end
    end

    def throttle!(action)
      return if QrLogin::RateLimiter.allow?(action, client_ip)

      response.headers['Retry-After'] = QrLogin::RateLimiter.retry_after(action).to_s
      render json: { error: 'rate_limited' }, status: :too_many_requests
    end

    def client_ip
      @client_ip ||= QrLogin::ClientIp.for(request)
    end

    def no_store
      response.headers['Cache-Control'] = 'no-store'
    end
  end
end
