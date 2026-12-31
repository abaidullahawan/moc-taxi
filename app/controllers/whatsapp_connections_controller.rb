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
    @templates = WhatsappTemplate.for_company(whatsapp_delivery_company).listed.to_a
    @lead_sources = LeadSource.order(:title).pluck(:title, :id)
    @activity = WhatsappActivity.for(whatsapp_delivery_company, numbers: @numbers)
    @calls = WhatsappCallActivity.for(whatsapp_delivery_company) if @numbers.any?(&:calls?) || WhatsappCall.exists?(company: whatsapp_delivery_company.to_s)
    @media_usage = media_usage
    @states = {}
    @health = {}
    return unless @configured

    begin
      @states = EvolutionApi.instances
      EvolutionApi.remember_instances(@states)
      @numbers.each { |n| n.remember_owner(@states[n.instance]) }
      @health = WhatsappHealth.for(@numbers, @states)
    rescue EvolutionApi::Error => e
      @gateway_error = e.message
    end
  end

  # PATCH: one card's form at a time, each changing only its own fields --
  # "New numbers as leads" (lead_mode, lead_source_id, and auto_lead_numbers[]:
  # the numbers whose new chats become leads automatically,
  # WhatsappNumber#auto_leads), "Welcome message"
  # (welcome_enabled, welcome_message), "Who sees the chats"
  # (share_all_chats), "Record calls" (call_recording), "Agent alerts"
  # (agent_alert_number_id), or, for the developer login only, the official
  # WhatsApp pilot switch (cloud_api_enabled).
  def update
    setting = WhatsappSetting.for(whatsapp_delivery_company)
    permitted = %i[lead_mode lead_source_id welcome_enabled welcome_message share_all_chats call_recording agent_alert_number_id]
    permitted << :cloud_api_enabled if current_user.developer?
    attrs = params.require(:whatsapp_setting).permit(*permitted)
    return update_cloud_pilot(setting, attrs[:cloud_api_enabled]) if attrs.key?(:cloud_api_enabled)
    return update_share_all(setting, attrs[:share_all_chats]) if attrs.key?(:share_all_chats)
    return update_call_recording(setting, attrs[:call_recording]) if attrs.key?(:call_recording)
    return update_agent_alerts(setting, attrs[:agent_alert_number_id]) if attrs.key?(:agent_alert_number_id)

    welcome = attrs.key?(:welcome_enabled) || attrs.key?(:welcome_message)

    auto_ids = nil
    if attrs.key?(:lead_mode)
      source_id = attrs[:lead_source_id].to_i
      setting.assign_attributes(lead_mode: attrs[:lead_mode],
                                lead_source_id: (source_id if source_id.positive? && LeadSource.exists?(id: source_id)))
      if params.key?(:auto_lead_numbers)
        auto_ids = Array(params[:auto_lead_numbers]).map(&:to_i) & whatsapp_numbers.map(&:id)
        if setting.auto_leads? && auto_ids.empty?
          return redirect_to whatsapp_connection_path(anchor: 'wa-leads'),
                             alert: 'Tick at least one number to create leads from automatically, or choose another option.'
        end
      end
    end
    setting.welcome_enabled = attrs[:welcome_enabled] if attrs.key?(:welcome_enabled)
    setting.welcome_message = attrs[:welcome_message].to_s.strip.presence if attrs.key?(:welcome_message)
    setting.updated_by_id = current_user.id

    anchor = welcome ? 'wa-welcome' : 'wa-leads'
    if setting.save
      save_auto_lead_numbers(auto_ids) if auto_ids
      redirect_to whatsapp_connection_path(anchor: anchor),
                  notice: welcome ? 'WhatsApp welcome message saved.' : 'WhatsApp lead settings saved.'
    else
      redirect_to whatsapp_connection_path(anchor: anchor), alert: setting.errors.full_messages.to_sentence
    end
  end

  private

  # The "Saved media" card's figures (WhatsappMediaFile.usage), or nil when
  # nothing is saved here or its table is not there yet.
  def media_usage
    return unless WhatsappMediaStore.enabled?

    WhatsappMediaFile.usage(whatsapp_delivery_company)
  rescue ActiveRecord::StatementInvalid => e
    Rails.logger.warn("[WhatsappConnections] media usage: #{e.message.first(200)}")
    nil
  end

  # Ticks exactly the numbers in ids (this company's only) for automatic leads.
  def save_auto_lead_numbers(ids)
    whatsapp_numbers.each do |number|
      wanted = ids.include?(number.id)
      number.update_columns(auto_leads: wanted, updated_at: Time.current) if number.auto_leads? != wanted
    end
  end

  # "Everyone sees every chat" (WhatsappChatsController.allowed?). Number
  # assignments are kept, so turning it off goes back to them.
  def update_share_all(setting, value)
    setting.share_all_chats = ActiveModel::Type::Boolean.new.cast(value)
    setting.updated_by_id = current_user.id
    if setting.save
      redirect_to whatsapp_connection_path(anchor: 'wa-access'),
                  notice: setting.share_all_chats? ? 'Everyone in the company now sees every WhatsApp chat.' : 'WhatsApp chats are back to each person’s own number and leads.'
    else
      redirect_to whatsapp_connection_path(anchor: 'wa-access'), alert: setting.errors.full_messages.to_sentence
    end
  end

  # "Record calls" (WhatsappSetting#call_recording). Calls already recorded
  # are kept when it is turned off; only new calls stop being recorded.
  def update_call_recording(setting, value)
    unless setting.has_attribute?(:call_recording)
      return redirect_to whatsapp_connection_path(anchor: 'wa-calls'),
                         alert: 'Call recording needs a database update first (migration 20261222193917).'
    end

    setting.call_recording = ActiveModel::Type::Boolean.new.cast(value)
    setting.updated_by_id = current_user.id
    if setting.save
      redirect_to whatsapp_connection_path(anchor: 'wa-calls'),
                  notice: setting.call_recording? ? 'WhatsApp calls are now recorded.' : 'WhatsApp calls are no longer recorded.'
    else
      redirect_to whatsapp_connection_path(anchor: 'wa-calls'), alert: setting.errors.full_messages.to_sentence
    end
  end

  # "Agent alerts" (LeadAgentAlertJob): the number they go out from, blank = off.
  def update_agent_alerts(setting, value)
    page = whatsapp_connection_path(anchor: 'wa-agent-alerts')
    unless setting.has_attribute?(:agent_alert_number_id)
      return redirect_to page, alert: 'Agent alerts need a database update first (migration 20261228142637).'
    end

    number = whatsapp_numbers.reject(&:cloud?).find { |n| n.id == value.to_i } if value.present?
    return redirect_to page, alert: 'Pick one of your QR-linked WhatsApp numbers.' if value.present? && number.nil?

    setting.agent_alert_number_id = number&.id
    setting.updated_by_id = current_user.id
    if setting.save
      redirect_to page, notice: number ? "Agents are now messaged about their new leads from “#{number.label}”." : 'Agents are no longer messaged about new leads.'
    else
      redirect_to page, alert: setting.errors.full_messages.to_sentence
    end
  end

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
