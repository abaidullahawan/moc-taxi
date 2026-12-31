# frozen_string_literal: true

# WhatsApps an agent when a lead is given to them, from the company number
# picked under Settings → WhatsApp → "Agent alerts"
# (WhatsappSetting#agent_alert_number_id), to the phone on their user account.
#
# The WhatsApp twin of LeadAssignmentPushJob: Lead#after_commit calls .enqueue
# for the same assignments (a new lead with an agent, the pool's pick, a lead
# routed on to the next agent, assigned by hand or by the API; never a lead
# you gave yourself), and it batches the same way, so a CSV import or a bulk
# assign is one message listing the leads, not one each.
#
# The lead's details are captured at enqueue time, while the caller is on the
# right tenant. The job reads only the central database, so it runs without
# the tenant lock, on the `pdf` queue like WhatsappWelcomeJob: the agent
# should hear at once, not after a long job.
class LeadAgentAlertJob < ApplicationJob
  queue_as :pdf
  self.tenant_lock = false

  # Not retried: a timeout can come back after WhatsApp already delivered the
  # text. A number that is not connected is waited for instead (#perform).
  sidekiq_options retry: false if respond_to?(:sidekiq_options)

  DELAY = 20.seconds
  LIST_LIMIT = 10
  MAX_DETAILS = 300
  # The number is unlinked or the gateway is down: look again this often, for
  # an hour. After that the alert is dropped; the lead is in the CRM anyway.
  RETRY_WAIT = 5.minutes
  MAX_ATTEMPTS = 12
  KEEP = 2.hours

  # tenant: the company's short key ("ews"), or nil on the default database.
  def self.enqueue(tenant, user_id, lead)
    company = tenant ? "#{Rails.env}_#{tenant}" : Rails.env.to_s
    return unless WhatsappSetting.agent_alert_number(company)
    return if User.where(id: user_id).pick(:phone).blank?

    queued = Sidekiq.redis do |r|
      r.rpush(key(company, user_id, :leads), entry(lead).to_json)
      r.expire(key(company, user_id, :leads), KEEP.to_i)
      r.set(key(company, user_id, :pending), 1, nx: true, ex: 10.minutes.to_i)
    end
    set(wait: DELAY).perform_later(company, user_id) if queued
  end

  def self.entry(lead)
    due = lead.try(:response_due_at)
    {
      id: lead.id,
      name: lead.name.to_s.squish.truncate(80),
      phone: lead.contact&.mobile.to_s.squish.truncate(60).presence,
      project: lead.lead_project&.title.to_s.squish.truncate(60).presence,
      source: lead.lead_source&.title.to_s.squish.truncate(60).presence,
      details: lead.short_details.to_s.strip.truncate(MAX_DETAILS).presence,
      # Lead routing's deadline, as in the push.
      due: due&.strftime(due.to_date == Date.current ? '%-l:%M %p' : '%a %-l:%M %p')
    }.compact
  end

  def self.key(company, user_id, name)
    "moc:lead_agent_alert:#{company}:#{user_id}:#{name}"
  end

  def perform(company, user_id, attempt = 1)
    # Cleared first: a lead queued after this line schedules a new job; one
    # queued before it is in the list taken below.
    Sidekiq.redis { |r| r.del(self.class.key(company, user_id, :pending)) }
    number = WhatsappSetting.agent_alert_number(company)
    phone = WhatsappShare.normalize_phone(User.where(id: user_id).pick(:phone))
    # Turned off, or the phone removed, since: nothing to keep.
    return take(company, user_id) unless number && phone

    gateway = connected_gateway(number)
    return try_later(company, user_id, attempt) unless gateway

    leads = take(company, user_id)
    return if leads.empty?

    sent = gateway.send_text(number: phone, text: message(company, leads))
    keep(number, sent, phone)
    Rails.logger.info("[LeadAgentAlert] #{company}: user #{user_id} told of #{leads.size} #{'lead'.pluralize(leads.size)}")
  rescue EvolutionApi::Error => e
    Rails.logger.warn("[LeadAgentAlert] #{company}: user #{user_id} not told: #{e.message}")
  end

  private

  # The leads waiting for this agent, each once, off the list.
  def take(company, user_id)
    list = self.class.key(company, user_id, :leads)
    taken, = Sidekiq.redis { |r| r.multi { |m| m.lrange(list, 0, -1); m.del(list) } }
    Array(taken).filter_map { |raw| JSON.parse(raw) rescue nil }.reverse.uniq { |l| l['id'] }.reverse
  end

  def connected_gateway(number)
    return unless EvolutionApi.configured?

    gateway = number.gateway
    gateway if gateway.state == 'open'
  rescue EvolutionApi::Error => e
    Rails.logger.warn("[LeadAgentAlert] #{number.instance}: not reachable: #{e.message}")
    nil
  end

  def try_later(company, user_id, attempt)
    if attempt >= MAX_ATTEMPTS
      dropped = take(company, user_id).size
      Rails.logger.warn("[LeadAgentAlert] #{company}: number not connected, #{dropped} dropped for user #{user_id}") if dropped.positive?
      return
    end
    self.class.set(wait: RETRY_WAIT).perform_later(company, user_id, attempt + 1)
  end

  def message(company, leads)
    leads.one? ? one_lead(company, leads.first) : several(company, leads)
  end

  def one_lead(company, lead)
    [
      '*New lead assigned to you*',
      [
        "Name: #{lead['name'].presence || "Lead ##{lead['id']}"}",
        ("Phone: #{lead['phone']}" if lead['phone']),
        ("Project: #{lead['project']}" if lead['project']),
        ("Source: #{lead['source']}" if lead['source'])
      ].compact.join("\n"),
      lead['details'],
      ("Please respond by #{lead['due']}." if lead['due']),
      link(company, lead['id'])
    ].compact_blank.join("\n\n")
  end

  def several(company, leads)
    rows = leads.first(LIST_LIMIT).each_with_index.map do |lead, i|
      "#{i + 1}. #{[lead['name'].presence || "Lead ##{lead['id']}", lead['phone'], lead['project']].compact.join(' · ')}"
    end
    more = leads.size - rows.size
    rows << "and #{more} more" if more.positive?
    due = leads.filter_map { |l| l['due'] }.first
    ["*#{leads.size} new leads assigned to you*", rows.join("\n"), ("Please respond by #{due}." if due), link(company, nil)]
      .compact_blank.join("\n\n")
  end

  # The push's link: PushSubscriptionsController#open_lead checks the company
  # first. None on the default database, which is no company.
  def link(company, lead_id)
    tenant = company.delete_prefix("#{Rails.env}_")
    options = Rails.application.config.action_mailer.default_url_options
    return if tenant == company || options.blank?

    Rails.application.routes.url_helpers.push_open_lead_url(**options, **{ tenant: tenant, id: lead_id }.compact)
  end

  # Into the app's copy of the chat, like every message it sends. Never fails
  # the job: the text is already on the agent's phone.
  def keep(number, sent, phone)
    WhatsappMessage.store(number, sent, phone: phone)
  rescue StandardError => e
    Rails.logger.warn("[LeadAgentAlert] #{number.instance}: not saved: #{e.class}: #{e.message}")
  end
end
