# Token auth for the JSON endpoints under /api, sent as
# `Authorization: Bearer <token>` or, for senders that can only configure a
# URL, an `access_token` param.
#
# Two kinds of token (ApiToken):
#   user    -- from POST /api/auth/login; reads are limited by that user's role.
#   company -- generated in Developer Tools for one company. Accepted only by
#              endpoints that declare `company_token: true` (lead intake);
#              everywhere else it must first be traded for a user token by
#              logging in.
# Both expire after ApiToken::TTL; an expired one gets a 401 with error
# "token_expired".
#
# The tenant DB comes from the token, never from request params, so a caller
# can only read or write its own company's data.
#
#   include ApiTokenAuthenticatable
#   api_token_auth only: [:index]
#   api_token_auth only: [:create], company_token: true
module ApiTokenAuthenticatable
  extend ActiveSupport::Concern

  SESSION_FILTERS = %i[
    set_company_type set_pos_setting default_accees
    get_request_referrer set_current_user check_subscription
  ].freeze

  class_methods do
    def api_token_auth(only:, company_token: false)
      skip_before_action :authenticate_user!,        only: only
      skip_before_action :verify_authenticity_token, only: only
      SESSION_FILTERS.each { |f| skip_before_action f, only: only, raise: false }

      before_action(only: only) { authenticate_via_token!(company_token: company_token) }
      before_action :switch_to_company_db!, only: only
      before_action :apply_acting_user!, only: only
    end
  end

  included do
    include ApiActingUser
  end

  private

  def authenticate_via_token!(company_token: false)
    raw = bearer_token || params[:access_token].to_s
    return render_unauthorized if raw.blank?

    if (api_token = ApiToken.find_by_raw(raw))
      return render_unauthorized if api_token.revoked?
      if api_token.expired?
        return render json: {
          error: 'token_expired',
          message: 'Token expired. Log in again, or ask for a new company token.'
        }, status: :unauthorized
      end
      if api_token.company_kind? && !company_token
        return render json: {
          error: 'login_required',
          message: 'This is a company token. Log in with it (POST /api/auth/login) and use the token that returns.'
        }, status: :unauthorized
      end

      @api_token = api_token
      @api_company = api_token.company
      @current_api_user = api_token.user
      api_token.touch_last_used!
    else
      # Tokens issued before ApiToken existed (users.authentication_token)
      # never expire. Still accepted so apps already in the field keep working;
      # Developer Tools > API Tokens revokes them.
      @current_api_user = User.find_by(authentication_token: raw)
      return render_unauthorized unless @current_api_user

      @api_company = @current_api_user.superAdmin&.company_type
    end
  end

  def render_unauthorized
    render json: { error: 'unauthorized', message: 'Unauthorized. Provide a valid bearer token.' }, status: :unauthorized
  end

  def switch_to_company_db!
    if @api_company.blank?
      return render json: { message: 'No company configured for this token.' }, status: :unprocessable_entity
    end

    RequestStore.store[:company_type] = @api_company
    ApplicationRecord.set_connection
  end

  def bearer_token
    header = request.headers['Authorization'].to_s
    header.start_with?('Bearer ') ? header.sub('Bearer ', '').strip : nil
  end
end
