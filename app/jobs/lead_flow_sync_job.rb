# "Sync missed leads" on an automation's Activity tab: pulls the leads Meta
# holds for the flow's form (or every form on its Page) since `since`, and
# runs each one not already in the flow's history. Covers webhook downtime,
# and leads from before the flow was switched on. Meta keeps leads 90 days.
#
# Runs under ActiveJobTenantLock (LeadFlowRunner switches tenant databases).
class LeadFlowSyncJob < ApplicationJob
  queue_as :default

  MAX_LEADS = 2000

  def perform(flow_id, since_iso = nil)
    flow = LeadFlow.find_by(id: flow_id)
    return if flow.nil? || flow.page_access_token.blank?

    since = since_iso.present? ? Time.zone.parse(since_iso) : 90.days.ago
    graph = MetaGraph.new(flow.page_access_token)
    form_ids = flow.form_id.present? ? [flow.form_id] : graph.forms(flow.page_id).map { |f| f['id'] }
    runner = LeadFlowRunner.new(flow)
    done = 0

    form_ids.each do |form_id|
      graph.form_leads(form_id, since: since, limit: MAX_LEADS - done).each do |lead|
        run = LeadFlowRun.create_or_find_by!(lead_flow_id: flow.id, leadgen_id: lead['id'].to_s) do |r|
          r.company = flow.company
          r.form_id = form_id
          r.source = 'sync'
        end
        next if run.done?

        runner.process(run, lead.merge('form_id' => form_id))
        done += 1
      end
      break if done >= MAX_LEADS
    end
    Rails.logger.info("[LeadFlowSync] flow #{flow.id}: #{done} lead(s) since #{since.iso8601}")
  rescue MetaGraph::Error => e
    Rails.logger.error("[LeadFlowSync] flow #{flow_id}: #{e.message}")
  end
end
