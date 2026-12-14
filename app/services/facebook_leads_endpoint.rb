# frozen_string_literal: true

# /webhooks/facebook-leads: Meta's Lead Ads webhook (LeadFlow), and since
# 2026-11-12 also Messenger and Instagram messages for the inbox (SocialInbox,
# entry[].messaging[] on the page and instagram objects), and since
# 2026-11-30 WhatsApp Cloud API events (object whatsapp_business_account,
# WhatsappCloudEvents) for official numbers.
#
#   GET   Meta's one-time verification: echoes hub.challenge when
#         hub.verify_token matches META_WEBHOOK_VERIFY_TOKEN.
#   POST  a leadgen event. Checked against X-Hub-Signature-256 (HMAC of the
#         raw body with META_APP_SECRET), then each change is matched to its
#         active flows (LeadFlow.for_event) and queued as a LeadFlowRun for
#         FacebookLeadJob. Answers 200 at once: Meta retries anything slower
#         or non-200, and the run's unique (flow, leadgen_id) key absorbs
#         those retries.
#
# A bare Rack endpoint like WhatsappEventsEndpoint: no login, no tenant switch
# (the flows and runs are on the central database), and no "Parameters:" log
# line, since the body is lead data.
class FacebookLeadsEndpoint
  PATH = '/webhooks/facebook-leads'
  MAX_BODY = 1.megabyte

  def self.call(env)
    request = ActionDispatch::Request.new(env)
    request.get? ? verify(request) : receive(request)
  end

  def self.verify(request)
    q = request.query_parameters
    token = MetaGraph.verify_token
    if q['hub.mode'] == 'subscribe' && token.present? &&
       ActiveSupport::SecurityUtils.secure_compare(token, q['hub.verify_token'].to_s)
      [200, { 'Content-Type' => 'text/plain' }, [q['hub.challenge'].to_s]]
    else
      reply(403)
    end
  end

  def self.receive(request)
    return reply(413) if request.content_length.to_i > MAX_BODY

    raw = request.raw_post.to_s
    return reply(401) unless MetaGraph.valid_signature?(raw, request.headers['X-Hub-Signature-256'])

    body = JSON.parse(raw.presence || '{}')
    if body['object'] == WhatsappCloudEvents::OBJECT
      capture_whatsapp(body)
      return reply(200)
    end

    queued = 0
    Array(body['entry']).each do |entry|
      Array(entry['changes']).each do |change|
        next unless change['field'] == 'leadgen'

        queued += enqueue(change['value'] || {})
      end
    end
    messages = capture_messages(body)
    Rails.logger.info("[FacebookLeads] #{body['object']} event → #{queued} run(s) queued") if queued.positive? || messages.zero?
    Rails.logger.info("[SocialInbox] #{body['object']} event → #{messages} messaging event(s)") if messages.positive?
    reply(200)
  rescue JSON::ParserError
    reply(400)
  end

  # Returns how many runs were queued.
  def self.enqueue(value)
    leadgen_id = value['leadgen_id'].to_s
    return 0 if leadgen_id.blank?

    flows = LeadFlow.for_event(value['page_id'], value['form_id'])
    Rails.logger.info("[FacebookLeads] page #{value['page_id']} form #{value['form_id']}: no active automation") if flows.empty?
    flows.sum do |flow|
      run = LeadFlowRun.create_or_find_by!(lead_flow_id: flow.id, leadgen_id: leadgen_id) do |r|
        r.company = flow.company
        r.form_id = value['form_id'].to_s.presence
        r.ad_id = value['ad_id'].to_s.presence
        r.source = 'webhook'
      end
      next 0 if run.done?

      FacebookLeadJob.perform_later(run.id)
      1
    end
  end

  # Messenger / Instagram messages (SocialInbox). Meta has one webhook URL per
  # object type, so they share this one with leadgen. A failure here must not
  # cost a lead, nor make Meta retry (and resend) the whole batch: logged, 200.
  def self.capture_messages(body)
    SocialInbox.capture(body)
  rescue StandardError => e
    Rails.logger.error("[SocialInbox] webhook: #{e.class}: #{e.message}")
    0
  end

  # WhatsApp Cloud API events (WhatsappCloudEvents), on this URL too: Meta
  # gives an app one webhook URL per object type, and this is the app's.
  # Logged and answered 200 on failure, so Meta does not resend the batch.
  def self.capture_whatsapp(body)
    handled = WhatsappCloudEvents.capture(body)
    Rails.logger.info("[WhatsappCloud] webhook → #{handled} event(s)")
  rescue StandardError => e
    Rails.logger.error("[WhatsappCloud] webhook: #{e.class}: #{e.message}")
  end

  def self.reply(status)
    [status, { 'Content-Type' => 'text/plain' }, []]
  end
end
