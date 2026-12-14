module Api
  class AuthController < ApplicationController
    skip_before_action :authenticate_user!,    only: [:login]
    skip_before_action :verify_authenticity_token, only: [:login]
    skip_before_action :set_company_type,      only: [:login], raise: false
    skip_before_action :set_pos_setting,       only: [:login], raise: false
    skip_before_action :default_accees,        only: [:login], raise: false
    skip_before_action :get_request_referrer,  only: [:login], raise: false
    skip_before_action :set_current_user,      only: [:login], raise: false
    skip_before_action :check_subscription,    only: [:login], raise: false

    # POST /api/auth/login
    #   Authorization: Bearer <company token>   (optional, or company_token= param)
    #   email, password, device_name?
    #
    # A user logs in with their own email and password and gets a user token:
    # every read made with it is limited by that user's role. The company token
    # (Developer Tools > API Tokens) is optional: sent, it must be valid and
    # the user must belong to its company; left out, the session uses the
    # user's own company.
    def login
      raw_company_token = bearer_token.presence || params[:company_token].to_s
      company_token = ApiToken.find_by_raw(raw_company_token) if raw_company_token.present?
      if raw_company_token.present? && !(company_token&.company_kind? && company_token.usable?)
        return render json: {
          error: 'invalid_company_token',
          message: 'The company token is invalid, revoked or expired.'
        }, status: :unauthorized
      end

      email    = params[:email].to_s.strip
      password = params[:password].to_s

      if email.blank? || password.blank?
        return render json: { message: 'Email and password are required.' }, status: :unprocessable_entity
      end

      user = User.find_by(email: email) || User.find_by(user_name: email)
      unless user&.valid_password?(password)
        return render json: { message: 'Invalid email or password.' }, status: :unauthorized
      end

      # Only said after the password checked out, so it reveals nothing to a
      # caller who doesn't already have the account.
      #
      # Falls back to the user's own company_type, as super_admin_company_name
      # does: superAdmin walks created_by_id, which is NULL for most
      # non-super-admins on prod, so it returns nil and every such user was
      # refused with wrong_company.
      user_company = user.superAdmin&.company_type.presence || user.company_type
      if user_company.blank?
        return render json: { message: 'No company configured for this account.' }, status: :unprocessable_entity
      end
      if company_token && user_company != company_token.company
        return render json: {
          error: 'wrong_company',
          message: 'This account does not belong to this company.'
        }, status: :forbidden
      end

      company_token&.touch_last_used!
      api_token, raw = ApiToken.issue_user!(user, parent: company_token, company: user_company,
                                                  name: params[:device_name])
      render json: {
        token: raw,
        token_expires_at: api_token.effective_expires_at.iso8601,
        user: {
          id: user.id.to_s,
          name: user.name,
          email: user.email
        },
        message: 'Login successful.'
      }, status: :ok
    end

    private

    def bearer_token
      header = request.headers['Authorization'].to_s
      header.start_with?('Bearer ') ? header.sub('Bearer ', '').strip : nil
    end
  end
end
