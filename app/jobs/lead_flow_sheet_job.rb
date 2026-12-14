# Adds one finished LeadFlowRun to the flow's Google Sheet (LeadFlowSheet).
# Queued by LeadFlowRunner after the CRM lead is saved, and by "Resend to
# sheet" on the Activity tab. A failure never touches the CRM lead: it is
# recorded in run.meta['sheet'] and retried a few times for Google hiccups.
#
# Keeps ActiveJobTenantLock (the default) so two leads never write the
# sheet's header row at the same moment.
class LeadFlowSheetJob < ApplicationJob
  queue_as :default

  MAX_ATTEMPTS = 4

  def perform(run_id, attempt = 1)
    run = LeadFlowRun.find_by(id: run_id)
    flow = run&.lead_flow
    return if flow.nil? || !run.done? || !LeadFlowSheet.enabled?(flow)

    line = LeadFlowSheet.deliver(flow, LeadFlowSheet.row_for(flow, run))
    record(run, 'status' => 'sent', 'row' => line, 'error' => nil)
  rescue GoogleApi::Error => e
    if !e.auth? && e.status.to_i != 404 && attempt < MAX_ATTEMPTS
      record(run, 'status' => 'retrying', 'error' => e.message)
      self.class.set(wait: (attempt**2).minutes).perform_later(run_id, attempt + 1)
    else
      record(run, 'status' => 'failed', 'error' => e.message)
    end
  end

  private

  def record(run, sheet)
    meta = (run.meta || {}).merge('sheet' => sheet.merge('at' => Time.current.iso8601))
    run.update_columns(meta: meta, updated_at: Time.current)
  end
end
