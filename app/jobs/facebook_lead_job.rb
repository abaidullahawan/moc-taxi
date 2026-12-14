# Creates the CRM lead for one Facebook lead (a LeadFlowRun queued by
# FacebookLeadsEndpoint, a retry, or a test). LeadFlowRunner does the work;
# a run already done is skipped, so Meta's duplicate deliveries are harmless.
#
# Runs under ActiveJobTenantLock (it switches tenant databases).
class FacebookLeadJob < ApplicationJob
  queue_as :default

  def perform(run_id)
    run = LeadFlowRun.find_by(id: run_id)
    return if run.nil? || run.done?

    flow = run.lead_flow
    return if flow.nil?

    LeadFlowRunner.new(flow).process(run)
  end
end
