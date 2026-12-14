# frozen_string_literal: true

# Guards for Settings → WhatsApp (WhatsappConnectionsController,
# WhatsappNumbersController).
#
# Admins only: linking a phone, and assigning users to it, decides whose
# number their PDFs and chats come from. The developer login is included (see
# developer? in role guards).
module WhatsappAdmin
  extend ActiveSupport::Concern

  private

  def require_whatsapp_admin
    return if current_user.super_admin? || current_user.admin? || current_user.developer?

    respond_to do |format|
      format.json { render json: { error: 'You are not authorized.' }, status: :forbidden }
      format.html { redirect_to root_path, alert: 'Only an admin can manage WhatsApp numbers.' }
    end
  end

  def require_gateway
    return if EvolutionApi.configured?

    respond_to do |format|
      format.json { render json: { error: 'The WhatsApp gateway is not configured on this server.' }, status: :service_unavailable }
      format.html { redirect_to whatsapp_connection_path, alert: 'The WhatsApp gateway is not configured on this server.' }
    end
  end

  # The users a number can be assigned to: everyone in this company
  # (users is shared by every company, see User#company_member_ids).
  def whatsapp_assignable_users
    @whatsapp_assignable_users ||= User.where(id: current_user.company_member_ids).order(:name).to_a
  end
end
