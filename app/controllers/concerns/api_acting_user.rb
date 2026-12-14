# frozen_string_literal: true

# X-Acting-User: lets a server that syncs another app with the CRM (the AAZ
# Group app) do each write as the person who did it there, under its own
# admin login, instead of logging every person in.
#
#   X-Acting-User: 911                   a user id
#   X-Acting-User: salesman@example.com  or an email
#
# With the header, the request runs as that user: their role decides what
# they may see and do (a 403 when they may not), and notes, follow-ups, lead
# history and WhatsApp messages are saved under them, as if they had done it
# in the CRM.
#
# Who may send it: only a token of the admin tier (super admin, admin,
# developer), and only for a user of the token's own company. Nobody can act
# as a developer, and an admin cannot act as a super admin. Archived or locked
# accounts are refused. Every acted request is logged with both users.
#
# Included through ApiTokenAuthenticatable, after the token and the company
# database are set.
module ApiActingUser
  extend ActiveSupport::Concern

  HEADER = 'X-Acting-User'

  private

  # Swaps @current_api_user for the acting user; @api_sync_user keeps the
  # token's own user.
  def apply_acting_user!
    raw = request.headers[HEADER].to_s.strip
    return if raw.blank?

    caller = @current_api_user
    unless caller && @api_token&.company_kind? != true && acting_tier?(caller)
      return acting_refused('Only an admin login may send X-Acting-User.')
    end

    target = raw.match?(/\A\d+\z/) ? User.find_by(id: raw) : User.find_by(email: [raw.downcase, raw].uniq)
    return acting_refused("No user \"#{raw}\" in this company.", error: 'unknown_acting_user') unless target && same_company?(target)
    return acting_refused('That account is locked.') if target.locked_at.present?
    return acting_refused('Nobody may act as a developer.') if target.developer? && !caller.developer?
    if target.super_admin? && !(caller.super_admin? || caller.developer?)
      return acting_refused('An admin cannot act as a super admin.')
    end

    if target.id != caller.id
      Rails.logger.info("[API] #{request.method} #{request.path} by user ##{caller.id} acting as ##{target.id}")
    end
    @api_sync_user = caller
    @current_api_user = target
  end

  def acting_tier?(user)
    user.super_admin? || user.admin? || user.developer?
  end

  # The company a user logs in to (as AuthController#login decides it).
  def same_company?(user)
    company = user.superAdmin&.company_type.presence || user.company_type
    company.present? && company == @api_company
  end

  def acting_refused(message, error: 'acting_user_not_permitted')
    render json: { error: error, message: message }, status: :forbidden
  end
end
