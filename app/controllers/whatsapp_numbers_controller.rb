# frozen_string_literal: true

# One of the company's WhatsApp numbers (WhatsappNumber), from Settings →
# WhatsApp (WhatsappConnectionsController#show).
#
#   POST   create        adds a number (label, users); it is linked afterwards
#   PATCH  update        renames it / changes its users
#   DELETE destroy       unlinks it and removes it from the gateway
#   POST   link          starts pairing; JSON { qr:, pairing_code:, state: }
#   GET    status        JSON { state: }, polled while the QR is on screen
#   DELETE unlink        unlinks the phone; the number and its users stay
#   POST   sync_history  "Sync chat history": unlinks the phone so it pairs
#                        again with its full history, then copies its chats in
#   PATCH  make_default  the number for everyone not assigned to another
#   POST   cloud         adds an official number (WhatsApp Cloud API): label,
#                        phone_number_id, waba_id, access_token; the token is
#                        checked against Meta before anything is saved
#   PATCH  cloud_token   replaces an official number's access token
#   POST   signup        finishes Meta's Embedded Signup ("Connect WhatsApp"):
#                        code, waba_id, phone_number_id from the popup; JSON
#                        { redirect: } or { error: } (WhatsappSignup)
#   POST   register      "Finish setup": registers an official number on the
#                        Cloud API again, with the PIN typed in (optional)
#   POST   calling       turns on WhatsApp voice calls for an official number
# Official numbers are only for companies in the Cloud API pilot
# (WhatsappSetting#cloud_api_enabled), and have no QR, link or unlink.
class WhatsappNumbersController < ApplicationController
  include WhatsappAdmin

  before_action :require_whatsapp_admin
  before_action :require_gateway, only: %i[link status unlink sync_history]
  before_action :set_number, except: %i[create create_cloud signup]
  before_action :require_cloud_pilot, only: %i[create_cloud cloud_token signup register calling]
  before_action :require_evolution_number, only: %i[link status unlink sync_history]

  def create_cloud
    whatsapp_numbers # files the company's original number first, as its default
    attrs = params.require(:whatsapp_number).permit(:label, :phone_number_id, :waba_id, :access_token, :make_default)
    phone_number_id = attrs[:phone_number_id].to_s.strip
    number = WhatsappNumber.new(
      company: whatsapp_delivery_company, created_by_id: current_user.id, provider: 'cloud',
      label: attrs[:label].to_s.squish.presence || 'Official WhatsApp',
      phone_number_id: phone_number_id, waba_id: attrs[:waba_id].to_s.strip,
      instance: WhatsappNumber.cloud_instance_name(phone_number_id), access_token: attrs[:access_token]
    )
    return redirect_to(whatsapp_connection_path(anchor: 'wa-cloud'), alert: number.errors.full_messages.to_sentence) unless number.valid?

    remember_cloud_profile(number)
    # Without this Meta sends the account's messages and ticks to no one
    # (Embedded Signup does it in WhatsappSignup#complete).
    number.gateway.subscribe_app(number.waba_id)
    number.save!
    number.make_default! if attrs[:make_default] == '1'
    redirect_to whatsapp_connection_path(anchor: "wa-number-#{number.id}"),
                notice: "“#{number.label}” (+#{number.phone}) was added. Messages to it now arrive in the WhatsApp inbox."
  rescue WhatsappCloudApi::Error => e
    redirect_to whatsapp_connection_path(anchor: 'wa-cloud'), alert: "Meta did not accept these details: #{e.message}"
  end

  def signup
    return render(json: { error: 'Connecting with Facebook is not set up on this server.' }, status: :service_unavailable) unless WhatsappSignup.available?

    whatsapp_numbers # files the company's original number first, as its default
    signup = WhatsappSignup.new(company: whatsapp_delivery_company, user: current_user)
    number = signup.complete(code: params[:code], waba_id: params[:waba_id], phone_number_id: params[:phone_number_id],
                             make_default: params[:make_default].to_s == '1')
    flash[:notice] = if number.registration_pending?
                       "“#{number.label}” is connected, but one step is left: #{number.registration_error}"
                     else
                       "“#{number.label}” (+#{number.phone}) is connected. Messages to it now arrive in the WhatsApp inbox."
                     end
    render json: { redirect: whatsapp_connection_path(anchor: "wa-number-#{number.id}") }
  rescue WhatsappSignup::Error, WhatsappCloudApi::Error => e
    Rails.logger.warn("[WhatsappSignup] #{whatsapp_delivery_company}: #{e.message}")
    render json: { error: e.message }, status: :unprocessable_entity
  end

  def register
    return redirect_to(whatsapp_connection_path, alert: 'Only an official number is registered on Meta.') unless @number.cloud?

    signup = WhatsappSignup.new(company: whatsapp_delivery_company, user: current_user)
    if signup.register(@number, params[:pin])
      redirect_to whatsapp_connection_path(anchor: "wa-number-#{@number.id}"), notice: "“#{@number.label}” is registered and ready."
    else
      redirect_to whatsapp_connection_path(anchor: "wa-number-#{@number.id}"), alert: @number.registration_error
    end
  rescue WhatsappSignup::Error => e
    redirect_to whatsapp_connection_path(anchor: "wa-number-#{@number.id}"), alert: e.message
  end

  def calling
    return redirect_to(whatsapp_connection_path, alert: 'Only an official number takes calls.') unless @number.cloud?

    @number.gateway.enable_calling
    redirect_to whatsapp_connection_path(anchor: "wa-number-#{@number.id}"),
                notice: "Calling is on for “#{@number.label}”. Customers see the call button in its chat; calls ring in the WhatsApp inbox."
  rescue WhatsappCloudApi::Error => e
    redirect_to whatsapp_connection_path(anchor: "wa-number-#{@number.id}"), alert: "Meta did not turn calling on: #{e.message}"
  end

  def cloud_token
    return redirect_to(whatsapp_connection_path, alert: 'Only an official number has an access token.') unless @number.cloud?

    @number.access_token = params.require(:whatsapp_number)[:access_token]
    return redirect_to(whatsapp_connection_path, alert: 'Paste the new access token.') if @number.access_token_ciphertext.blank?

    remember_cloud_profile(@number)
    @number.save!
    redirect_to whatsapp_connection_path(anchor: "wa-number-#{@number.id}"), notice: "“#{@number.label}” has its new access token."
  rescue WhatsappCloudApi::Error => e
    redirect_to whatsapp_connection_path(anchor: "wa-number-#{@number.id}"), alert: "Meta did not accept that token: #{e.message}"
  end

  def create
    whatsapp_numbers # files the company's original number first, as its default
    company = whatsapp_delivery_company
    number = WhatsappNumber.new(number_params.merge(company: company, created_by_id: current_user.id,
                                                    instance: WhatsappNumber.new_instance_name(company)))
    if number.save
      redirect_to whatsapp_connection_path(anchor: "wa-number-#{number.id}"),
                  notice: "“#{number.label}” was added. Show its QR code to link the phone."
    else
      redirect_to whatsapp_connection_path, alert: number.errors.full_messages.to_sentence
    end
  end

  def update
    if @number.update(number_params)
      redirect_to whatsapp_connection_path(anchor: "wa-number-#{@number.id}"), notice: "“#{@number.label}” was saved."
    else
      redirect_to whatsapp_connection_path, alert: @number.errors.full_messages.to_sentence
    end
  end

  # The phone is unlinked and the instance deleted on the gateway first; a
  # gateway that cannot be reached keeps the number, so no linked session is
  # left behind with nothing in the app pointing at it.
  def destroy
    if whatsapp_numbers.size <= 1
      return redirect_to whatsapp_connection_path, alert: 'A company keeps at least one number. Unlink it instead.'
    end

    # An official number stays registered on Meta; it only leaves the app.
    if !@number.cloud? && EvolutionApi.configured?
      @number.gateway.logout
      @number.gateway.delete_instance
      EvolutionApi.forget_instances
    end
    @number.destroy!
    whatsapp_numbers.reject { |n| n.id == @number.id }.first.make_default! if @number.is_default?
    redirect_to whatsapp_connection_path, notice: "“#{@number.label}” was removed."
  rescue EvolutionApi::Error => e
    redirect_to whatsapp_connection_path, alert: e.message
  end

  def link
    return render json: { state: 'open' } if @number.gateway.connected?

    render json: @number.gateway.connect.merge(state: 'connecting')
  rescue EvolutionApi::Error => e
    render json: { error: e.message }, status: :service_unavailable
  end

  def status
    state = @number.gateway.state || 'close'
    # Paired again after "Sync chat history": copy its chats in.
    WhatsappHistoryBackfillJob.linked!(@number) if state == 'open'
    render json: { state: state }
  rescue EvolutionApi::Error => e
    render json: { error: e.message }, status: :service_unavailable
  end

  # "Sync chat history": WhatsApp sends a linked device the phone's older
  # chats only while pairing, so the phone is unlinked and paired again, this
  # time asking for all of it (EvolutionApi#connect). The page then opens the
  # number's QR on its own (?pair=), and once the phone is back the chats are
  # copied into the app (WhatsappHistoryBackfillJob).
  def sync_history
    @number.gateway.logout
    EvolutionApi.forget_instances
    @number.update_columns(phone: nil, profile_name: nil, updated_at: Time.current)
    WhatsappHistoryBackfillJob.request!(@number)
    redirect_to whatsapp_connection_path(pair: @number.id, anchor: "wa-number-#{@number.id}"),
                notice: "Scan the QR code with the phone of “#{@number.label}” to bring in its full chat history."
  rescue EvolutionApi::Error => e
    redirect_to whatsapp_connection_path, alert: e.message
  end

  def unlink
    @number.gateway.logout
    EvolutionApi.forget_instances
    @number.update_columns(phone: nil, profile_name: nil, updated_at: Time.current)
    redirect_to whatsapp_connection_path(anchor: "wa-number-#{@number.id}"), notice: "“#{@number.label}” was unlinked."
  rescue EvolutionApi::Error => e
    redirect_to whatsapp_connection_path, alert: e.message
  end

  def make_default
    @number.make_default!
    redirect_to whatsapp_connection_path(anchor: "wa-number-#{@number.id}"),
                notice: "“#{@number.label}” is now the default number."
  end

  private

  # The number's phone and verified name as Meta has them, which also proves
  # the token, ids and number belong together. Raises WhatsappCloudApi::Error.
  def remember_cloud_profile(number)
    profile = number.gateway.profile
    number.token_expires_at = WhatsappSignup.token_expiry(number.access_token)
    number.phone = profile['display_phone_number'].to_s.delete('^0-9').first(20).presence || number.phone
    number.profile_name = profile['verified_name'].to_s.first(255).presence || number.profile_name
  end

  def require_cloud_pilot
    return if WhatsappSetting.cloud_api?(whatsapp_delivery_company)

    redirect_to whatsapp_connection_path, alert: 'Official WhatsApp numbers are not available for this company yet.'
  end

  def require_evolution_number
    return unless @number&.cloud?

    respond_to do |format|
      format.json { render json: { error: 'An official number is connected on Meta, not with a QR code.' }, status: :unprocessable_entity }
      format.html { redirect_to whatsapp_connection_path, alert: 'An official number is connected on Meta, not with a QR code.' }
    end
  end

  # Only this company's numbers.
  def set_number
    @number = whatsapp_numbers.find { |n| n.id == params[:id].to_i }
    return if @number

    respond_to do |format|
      format.json { render json: { error: 'That number was not found.' }, status: :not_found }
      format.html { redirect_to whatsapp_connection_path, alert: 'That number was not found.' }
    end
  end

  # user_ids keeps only this company's users. The form always sends the key
  # (a blank hidden value), so unticking everyone clears the list.
  def number_params
    permitted = params.require(:whatsapp_number).permit(:label, user_ids: [])
    if permitted.key?(:user_ids)
      allowed = whatsapp_assignable_users.map(&:id)
      permitted[:user_ids] = Array(permitted[:user_ids]).map(&:to_i) & allowed
    end
    permitted[:label] = permitted[:label].to_s.squish if permitted.key?(:label)
    permitted
  end
end
