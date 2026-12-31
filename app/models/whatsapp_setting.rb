# frozen_string_literal: true

# A company's WhatsApp settings, edited on Settings → WhatsApp
# (WhatsappConnectionsController#update). One row per company, made on first
# save; a company without one has every option off.
#
# lead_mode: what happens to a WhatsApp number that is not in the CRM yet
# (no lead, customer or supplier has it as mobile):
#   off     nothing
#   manual  the chat in the WhatsApp inbox shows a "Create lead" button
#   auto    the button, and a lead is made on the number's first message
#           (WhatsappAutoLead → WhatsappLeadJob)
# lead_source_id: the tenant's LeadSource those leads get; blank uses one
# titled "WhatsApp" if the company has it.
#
# welcome_enabled / welcome_message: a reply sent on its own to someone's
# first message to one of the company's numbers (WhatsappWelcome). The text
# is kept when the welcome is switched off.
#
# cloud_api_enabled: the pilot switch for WhatsApp's official Cloud API.
# Off for every company; only a developer can turn it on (Settings →
# WhatsApp). With it on the company may add official numbers
# (WhatsappNumber provider 'cloud'), and the Cloud API webhook
# (WhatsappCloudEvents) accepts their events; with it off both are ignored and
# the company keeps Evolution only, exactly as before.
#
# share_all_chats: "Everyone sees every chat". With it on, every member of
# the company has the whole inbox of every number, as super admins do
# (WhatsappChatsController.allowed?): the switcher, "All numbers", sending
# from any number and the call ringer. Off: super admins, admins and developers see
# every number, others their assigned number or their own leads' chats.
#
# call_recording: "Record calls". With it on, WhatsApp calls carried by the
# wa_voice service (QR-linked numbers) are recorded, both voices in one file
# kept on that server (WaVoice#ticket asks for it when the call starts); the
# team plays them on the call log and Settings → WhatsApp → Calls. Off: no
# call is recorded. Calls on official (Cloud API) numbers are not recorded.
#
# agent_alert_number_id: "Agent alerts". The company number that messages an
# agent on WhatsApp when a lead is given to them (LeadAgentAlertJob); nil is
# off. QR-linked numbers only: an official (Cloud API) number may not write
# first to someone without a template Meta has approved.
#
# Central database, like WhatsappNumber: the webhook reads it without
# switching tenant. `company` is the tenant's connection key.
class WhatsappSetting < ApplicationRecord
  establish_connection Rails.env.to_sym

  LEAD_MODES = %w[off manual auto].freeze

  # Central tables may be absent when schema_migrations is ahead of the DB.
  def self.schema_ready?
    connection.table_exists?(:whatsapp_settings)
  rescue Mysql2::Error, ActiveRecord::StatementInvalid
    false
  end

  # Safe for views and webhooks when the table has not been created yet.
  def self.leads_on_for?(company)
    return false unless schema_ready?

    find_or_initialize_by(company: company.to_s).leads_on?
  rescue Mysql2::Error, ActiveRecord::StatementInvalid
    false
  end

  validates :company, presence: true, uniqueness: true
  # The chat dock's limit for a message too (WhatsappChatsController::MAX_TEXT).
  MAX_WELCOME = 4000

  validates :lead_mode, inclusion: { in: LEAD_MODES }
  # The pilot switch decides whether calls ring on every page (WhatsappCallRingerHelper).
  after_commit { WhatsappCallRingerHelper.forget(company) }
  validates :welcome_message, length: { maximum: MAX_WELCOME }
  validates :welcome_message, presence: { message: 'is needed to turn the welcome message on' }, if: :welcome_enabled?

  # The company's settings; an unsaved row with the defaults if it has none.
  def self.for(company)
    find_or_initialize_by(company: company.to_s)
  end

  # The pilot switch, read without making a row.
  def self.cloud_api?(company)
    where(company: company.to_s, cloud_api_enabled: true).exists?
  end

  # "Everyone sees every chat", read without making a row. Asked on every page
  # (the sidebar, the call ringer), so once a request per company.
  def self.share_all_chats?(company)
    memo = (RequestStore.store[:whatsapp_share_all_chats] ||= {})
    key = company.to_s
    return memo[key] if memo.key?(key)

    memo[key] = where(company: key, share_all_chats: true).exists?
  end

  # "Record calls", read without making a row; asked as each call starts.
  def self.call_recording?(company)
    column_names.include?('call_recording') && where(company: company.to_s, call_recording: true).exists?
  end

  # The number agent alerts go out from, or nil when they are off, the number
  # was removed, or the database is not migrated yet. Asked as leads are saved.
  def self.agent_alert_number(company)
    return unless column_names.include?('agent_alert_number_id')

    id = where(company: company.to_s).pick(:agent_alert_number_id)
    WhatsappNumber.find_by(id: id, company: company.to_s, provider: 'evolution') if id
  end

  def leads_on?
    lead_mode != 'off'
  end

  def auto_leads?
    lead_mode == 'auto'
  end

  # A welcome message is on and has something to say.
  def welcome?
    welcome_enabled? && welcome_message.to_s.strip.present?
  end
end
