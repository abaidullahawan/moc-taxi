# Push-notifies an agent that leads were assigned to them (WebPushNotifier).
#
# Lead#after_commit calls LeadAssignmentPushJob.enqueue for every assignment:
# a lead created with or auto-assigned an agent, a reassignment from the form,
# the listing row, bulk assign, pool auto-assign or the API. Assigning a lead
# to yourself sends nothing.
#
# Batched like NewLeadAlertJob: each assignment is queued in Redis per company
# and agent, and one job a few seconds later sends whatever piled up. Bulk
# assigning 40 leads is one "40 new leads assigned to you", not 40 buzzes.
#
# The lead's name and project are captured at enqueue time, while the request
# is still on the right tenant, so this job only reads the central DB
# (PushSubscription) and never switches the process's tenant connection.
class LeadAssignmentPushJob < ApplicationJob
  queue_as :default

  DELAY = 5.seconds
  LIST_NAMES = 3

  def self.enqueue(tenant, user_id, lead)
    return unless WebPushNotifier.configured?
    # No browser of theirs ever subscribed: nothing to batch.
    return unless PushSubscription.where(user_id: user_id).exists?

    entry = { id: lead.id, name: lead.name.to_s.squish.truncate(60), project: lead.lead_project&.title.to_s.squish.truncate(40) }
    # Lead routing's deadline (LeadAssignment), so the agent knows the clock is running.
    due = lead.try(:response_due_at)
    entry[:due] = due.strftime(due.to_date == Date.current ? '%-l:%M %p' : '%a %-l:%M %p') if due
    queued = Sidekiq.redis do |r|
      r.rpush(key(tenant, user_id, :leads), entry.to_json)
      r.expire(key(tenant, user_id, :leads), 1.hour.to_i)
      r.set(key(tenant, user_id, :pending), 1, nx: true, ex: 10.minutes.to_i)
    end
    set(wait: DELAY).perform_later(tenant, user_id) if queued
  end

  def self.key(tenant, user_id, name)
    "moc:lead_push:#{Rails.env}:#{tenant}:#{user_id}:#{name}"
  end

  def perform(tenant, user_id)
    # Cleared first: an assignment queued after this line schedules a new job;
    # one queued before it is in the list taken below.
    leads = Sidekiq.redis do |r|
      r.del(self.class.key(tenant, user_id, :pending))
      list = self.class.key(tenant, user_id, :leads)
      taken, = r.multi do |m|
        m.lrange(list, 0, -1)
        m.del(list)
      end
      Array(taken)
    end
    leads = leads.filter_map { |raw| JSON.parse(raw) rescue nil }.uniq { |l| l['id'] }
    return if leads.empty?

    WebPushNotifier.deliver(user_id, **message(tenant, leads))
  end

  private

  def message(tenant, leads)
    if leads.one?
      lead = leads.first
      {
        title: lead['due'] ? "New lead — respond by #{lead['due']}" : 'New lead assigned to you',
        body: [lead['name'].presence || "Lead ##{lead['id']}", lead['project'].presence].compact.join(' · '),
        url: open_url(tenant, lead['id']),
        tag: "lead-#{tenant}-#{lead['id']}"
      }
    else
      names = leads.first(LIST_NAMES).map { |l| l['name'].presence || "Lead ##{l['id']}" }
      more = leads.size - names.size
      due = leads.filter_map { |l| l['due'] }.first
      {
        title: due ? "#{leads.size} new leads — respond by #{due}" : "#{leads.size} new leads assigned to you",
        body: names.join(', ') + (more.positive? ? " and #{more} more" : ''),
        url: open_url(tenant, nil),
        tag: "leads-#{tenant}"
      }
    end
  end

  # PushSubscriptionsController#open_lead checks the company before opening.
  def open_url(tenant, lead_id)
    Rails.application.routes.url_helpers.push_open_lead_path({ tenant: tenant, id: lead_id }.compact)
  end
end
