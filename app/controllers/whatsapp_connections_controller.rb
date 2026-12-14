# frozen_string_literal: true

# Settings → WhatsApp (/settings/whatsapp): this company's WhatsApp numbers
# (WhatsappNumber), each linked to the Evolution API gateway by QR code, for
# "Send PDF on WhatsApp" and the chat dock; and the company's WhatsApp
# settings (WhatsappSetting), saved by #update.
#
# The page lists the numbers with their state; adding, editing, linking and
# removing them is WhatsappNumbersController. Its "Reply templates" card
# (WhatsappTemplate) is saved by WhatsappTemplatesController.
class WhatsappConnectionsController < ApplicationController
  include WhatsappAdmin

  before_action :require_whatsapp_admin

  def show
    @configured = EvolutionApi.configured?
    @numbers = whatsapp_numbers
    @users = whatsapp_assignable_users
    @setting = WhatsappSetting.for(whatsapp_delivery_company)
    @templates = WhatsappTemplate.for_company(whatsapp_delivery_company).to_a
    @lead_sources = LeadSource.order(:title).pluck(:title, :id)
    @states = {}
    return unless @configured

    begin
      @states = EvolutionApi.instances
      EvolutionApi.remember_instances(@states)
      @numbers.each { |n| n.remember_owner(@states[n.instance]) }
    rescue EvolutionApi::Error => e
      @gateway_error = e.message
    end
  end

  # PATCH: one card's form at a time, each changing only its own fields --
  # "New numbers as leads" (lead_mode, lead_source_id), "Welcome message"
  # (welcome_enabled, welcome_message), or, for the developer login only, the
  # official WhatsApp pilot switch (cloud_api_enabled).
  def update
    setting = WhatsappSetting.for(whatsapp_delivery_company)
    permitted = %i[lead_mode lead_source_id welcome_enabled welcome_message]
    permitted << :cloud_api_enabled if current_user.developer?
    attrs = params.require(:whatsapp_setting).permit(*permitted)
    return update_cloud_pilot(setting, attrs[:cloud_api_enabled]) if attrs.key?(:cloud_api_enabled)

    welcome = attrs.key?(:welcome_enabled) || attrs.key?(:welcome_message)

    if attrs.key?(:lead_mode)
      source_id = attrs[:lead_source_id].to_i
      setting.assign_attributes(lead_mode: attrs[:lead_mode],
                                lead_source_id: (source_id if source_id.positive? && LeadSource.exists?(id: source_id)))
    end
    setting.welcome_enabled = attrs[:welcome_enabled] if attrs.key?(:welcome_enabled)
    setting.welcome_message = attrs[:welcome_message].to_s.strip.presence if attrs.key?(:welcome_message)
    setting.updated_by_id = current_user.id

    anchor = welcome ? 'wa-welcome' : 'wa-leads'
    if setting.save
      redirect_to whatsapp_connection_path(anchor: anchor),
                  notice: welcome ? 'WhatsApp welcome message saved.' : 'WhatsApp lead settings saved.'
    else
      redirect_to whatsapp_connection_path(anchor: anchor), alert: setting.errors.full_messages.to_sentence
    end
  end

  private

  # Turning the pilot off keeps the company's official numbers, but their
  # events are ignored and no new one can be added until it is on again.
  def update_cloud_pilot(setting, value)
    setting.cloud_api_enabled = ActiveModel::Type::Boolean.new.cast(value)
    setting.updated_by_id = current_user.id
    if setting.save
      redirect_to whatsapp_connection_path(anchor: 'wa-cloud'),
                  notice: setting.cloud_api_enabled? ? 'Official WhatsApp (Cloud API) is on for this company.' : 'Official WhatsApp (Cloud API) is off for this company.'
    else
      redirect_to whatsapp_connection_path(anchor: 'wa-cloud'), alert: setting.errors.full_messages.to_sentence
    end
  end
end
