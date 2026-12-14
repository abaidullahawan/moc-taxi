# frozen_string_literal: true

# The WhatsApp chat dock (shared/_whatsapp_chat_dock): one of the company's
# linked WhatsApp numbers (WhatsappNumber) as a Messenger-style panel, opened
# from the WhatsApp button on the leads page. That is the user's own number
# (WhatsappNumber.pick_for); the whole inbox can switch with ?wa_number= on
# every request.
#
#   GET  inbox     HTML: Inbox → WhatsApp, the same dock laid out as a full
#                  page (whatsapp_chats/inbox); ?number= opens that chat.
#                  The whole inbox only (.allowed?)
#   GET  index     JSON { state:, live:, chats: [...], number:, numbers: }; state
#                  other than 'open' means not linked, and the dock shows how
#                  to link it; live is the ActionCable ticket for new messages
#                  (WhatsappLive); number is the one shown, numbers the
#                  switcher's choices (see #number_choice)
#   GET  live_ticket  JSON { live: } only, for a closed dock (see #live_ticket)
#   GET  messages  JSON { messages: [...] } for ?jid= (and its ?alt[]=
#                  addresses, see WhatsappInbox.chats), oldest first
#   POST create    sends params[:text] to ?jid= or ?number=; JSON { jid:, sent_jid:, id: }
#   POST media     sends a photo or PDF (params[:file], caption params[:text]);
#                  JSON as for create
#   GET  file/:id  a message's photo / PDF / other file, downloaded via Evolution
#   POST read      marks ?jid='s latest incoming messages read on the phone
#   POST lead      "Create lead" for a chat whose number is not in the CRM
#                  (#make_lead; Settings → WhatsApp turns it on)
#   GET  templates the composer's saved replies (WhatsappTemplate)
#   GET  cloud_templates      an official number's approved Meta templates
#   POST send_cloud_template  sends one (the only way past the 24-hour window)
#
# An official number (WhatsappNumber#cloud?, WhatsApp Cloud API) works through
# the same actions: its gateway (WhatsappCloudApi) answers like Evolution,
# reading chats and history from the app's own copy. messages then also
# answers cloud: { window_open: } so the composer knows whether free text can
# go out or a template is needed.
#
# Super admins (.allowed?) get every chat on the company's phone, not just the
# ones with leads. Everyone else gets one lead's chat at a time, opened from
# that lead's row: index needs ?number=, and every chat must be the number of
# one of their own leads (the leads page's scope, get_leads_scope_for_role).
# Messages go out one per click; nothing here sends to more than one chat
# (bulk sending gets a number banned).
class WhatsappChatsController < ApplicationController
  include V2::Concerns::LeadsDashboardStats

  before_action :require_jid, only: %i[messages read]
  before_action :require_lead_chat, only: %i[messages read], unless: :inbox_user?

  MAX_TEXT = 4000
  MESSAGES = 40
  # WhatsApp's own limit for photos is 16 MB; PDFs are kept to the same so a
  # send fits in one web request.
  MAX_FILE = 16.megabytes
  # What #file lets the browser open rather than download.
  INLINE_TYPES = %w[image/jpeg image/png image/webp image/gif application/pdf].freeze
  MEDIA_TYPES = {
    'image/jpeg' => 'image', 'image/png' => 'image', 'image/webp' => 'image',
    'application/pdf' => 'document'
  }.freeze

  # The page itself holds no chats: the dock fetches them from #index, so a
  # gateway that is down or unlinked shows in the page, not as an error here.
  def inbox
    return redirect_to(root_path, alert: 'Only a super admin can open the WhatsApp inbox.') unless inbox_user?

    @open_number = WhatsappShare.normalize_phone(params[:number]).presence
    @open_name = params[:name].to_s.strip.first(80).presence
  end

  # GET live: JSON { live: } -- just the ActionCable ticket, so a closed dock
  # can hear new messages (and ring) without fetching the whole chat list from
  # the gateway on every page load. The whole inbox only; live is null when
  # live updates are not set up. WhatsappLive.ensure_webhook is cached.
  def live_ticket
    return render_error('Only the whole inbox has a live feed.', :forbidden) unless inbox_user?
    return render json: { live: nil } unless gateway_available?

    render json: { live: live }
  rescue EvolutionApi::Error => e
    render_error(e.message, :service_unavailable)
  end

  # Without the whole inbox: ?number= (one of the user's leads), and the list
  # holds that number's chat only, if it has one yet.
  def index
    unless inbox_user?
      number = lead_number(params[:number])
      return render_error('That number is not one of your leads.', :forbidden) unless number
    end
    return render json: { state: 'not_configured' } unless gateway_available?

    state = gateway.state || 'close'
    return render json: { state: state, **number_choice } unless state == 'open'

    raw = gateway.chats
    known = contacts
    # Evolution's own LID → phone answers win over the contacts match.
    phones = WhatsappInbox.contact_lid_phones(known).merge(lid_phones(WhatsappInbox.unresolved_lids(raw)))
    chats = WhatsappInbox.chats(raw, known, lid_phones: phones, crm_names: crm_names(raw, phones))
    if number
      chats = chats.select { |chat| chat[:phone] == number }
      remember_lid_phones(chats, number)
    end
    render json: { state: state, live: live(number), chats: apply_read_marks(chats), **number_choice }
  rescue EvolutionApi::Error => e
    render_error(e.message, :service_unavailable)
  end

  def messages
    raw = raw_messages
    keep_messages(raw, phone: jid_phone(@jid))
    reply = { jid: @jid, messages: WhatsappInbox.messages(raw).last(MESSAGES) }
    # An official number: { window_open: } (see cloud_window).
    reply[:cloud] = { window_open: cloud_window(@jids) } if dock_number.cloud?
    render json: reply
  rescue EvolutionApi::Error => e
    render_error(e.message, :service_unavailable)
  end

  # GET lead/:lead_id: the lead page's WhatsApp history card. The last
  # HISTORY_WINDOW of messages with the lead's phone(s), from the app's own
  # copy (WhatsappMessage), across every company number -- including numbers
  # since unlinked or removed. Each linked number is topped up from the
  # gateway in the background (WhatsappHistoryJob: all of the window the first
  # time, the newest page after that, at most every 10 minutes), so the reply
  # never waits on the gateway, and one that is down or wiped still leaves the
  # saved history. syncing: true while that runs; the card asks again. JSON:
  #   { state:, contact: { name:, phones:, whatsapp_name:, assigned_to: },
  #     numbers: [{ id:, label:, phone:, users: [names], count:, is_default: }],
  #     messages: [... WhatsappMessage#as_message ..., number_id:, sent_by:, file_url:],
  #     send: { from:, choices:, to: [phones] } or { reason: },
  #     since:, truncated:, syncing:, errors: [] }
  # state other than 'open' (no phone on the lead, nothing saved and no
  # gateway) says why there is nothing. Read-only, and only for a lead in the
  # user's own scope (the leads page's, get_leads_scope_for_role) -- including
  # numbers the user cannot send from, since the point is to see who already
  # talked to them.
  HISTORY_WINDOW = 3.months
  HISTORY_MAX = 600 # returned, newest kept

  def lead_history
    lead = @lead = get_leads_scope_for_role.includes(:contact, :assigned_user).find_by(id: params[:lead_id])
    return render_error('That lead is not one of yours.', :not_found) unless lead

    phones = lead_phones(lead)
    contact = { name: lead.name, phones: phones, assigned_to: lead.assigned_user&.name, whatsapp_name: nil }
    since = HISTORY_WINDOW.ago
    reply = { contact: contact, since: since.iso8601, numbers: [], messages: [], errors: [], truncated: false,
              syncing: false }
    return render json: reply.merge(state: 'no_phone') if phones.empty?

    gateway_state = top_up_history(phones, since, reply)

    rows = WhatsappMessage.where(company: whatsapp_delivery_company, phone: phones)
                          .where(sent_at: since..).order(sent_at: :desc, id: :desc).limit(HISTORY_MAX + 1).to_a
    reply[:truncated] = rows.size > HISTORY_MAX
    rows = rows.first(HISTORY_MAX).reverse
    reply[:send] = send_options(gateway_state)
    return render json: reply.merge(state: gateway_state) if rows.empty? && gateway_state != 'open'

    contact[:whatsapp_name] = rows.reverse.find { |r| !r.from_me && r.push_name.present? }&.push_name
    numbers = whatsapp_numbers.index_by(&:id)
    user_names = User.where(id: rows.filter_map(&:sent_by_user_id) | numbers.values.flat_map(&:assigned_user_ids))
                     .pluck(:id, :name).to_h
    own = WhatsappNumber.pick_for(whatsapp_numbers, current_user)

    reply[:messages] = rows.map do |row|
      number = numbers[row.whatsapp_number_id]
      row.as_message.merge(
        number_id: row.whatsapp_number_id,
        sent_by: (user_names[row.sent_by_user_id] if row.sent_by_user_id),
        file_url: (whatsapp_chat_file_path(row.message_id, wa_number: number.id) if row.media && number && (inbox_user? || number.id == own&.id))
      )
    end
    reply[:numbers] = rows.group_by(&:whatsapp_number_id).map do |id, list|
      number = numbers[id]
      {
        id: id, label: number&.label || 'Removed number', phone: number&.phone, count: list.size,
        users: Array(number&.assigned_user_ids).filter_map { |uid| user_names[uid] }, is_default: number&.is_default? || false
      }
    end
    render json: reply.merge(state: 'open')
  end

  def create
    text = params[:text].to_s.strip
    return render_error('Type a message first.', :unprocessable_entity) if text.blank?
    return render_error("Messages can be at most #{MAX_TEXT} characters.", :unprocessable_entity) if text.length > MAX_TEXT

    jid = target_jid or return
    render json: sent(jid, gateway.send_text(number: jid, text: text))
  rescue EvolutionApi::Error => e
    render_error(e.message, :service_unavailable)
  end

  # POST media: a photo or PDF (params[:file]) with an optional caption
  # (params[:text]) to ?jid= or ?number=. The type is read from the file's
  # bytes, not its name or the browser's word for it.
  def media
    file = params[:file]
    return render_error('Choose a photo or PDF to send.', :unprocessable_entity) unless file.respond_to?(:read)
    return render_error("Files can be at most #{MAX_FILE / 1.megabyte} MB.", :unprocessable_entity) if file.size > MAX_FILE

    mime = Marcel::MimeType.for(file.tempfile, name: file.original_filename)
    kind = MEDIA_TYPES[mime]
    return render_error('Only photos (JPG, PNG, WebP) and PDFs can be sent.', :unprocessable_entity) unless kind

    caption = params[:text].to_s.strip
    return render_error("Captions can be at most #{MAX_TEXT} characters.", :unprocessable_entity) if caption.length > MAX_TEXT

    jid = target_jid or return
    name = File.basename(file.original_filename.to_s).presence || (kind == 'image' ? 'photo.jpg' : 'document.pdf')
    render json: sent(jid, gateway.send_media(number: jid, data: file.read, mimetype: mime, file_name: name,
                                              caption: caption, mediatype: kind))
  rescue EvolutionApi::Error => e
    render_error(e.message, :service_unavailable)
  end

  # GET file/:id: a message's photo, video, voice note or document, fetched
  # from WhatsApp through Evolution, so the dock can show a photo full size
  # and open a PDF. Photos and PDFs open in the browser; anything else
  # downloads, so a file can never run as a page on this site. Cached in the
  # browser for a day: a message's media never changes.
  def file
    id = params[:id].to_s
    return head(:not_found) unless id.match?(/\A[A-Za-z0-9_-]{6,80}\z/)

    media = gateway.media(id)
    data = Base64.decode64(media['base64'].to_s)
    return render(plain: 'That file is no longer available on WhatsApp.', status: :not_found) if data.empty?

    mime = media['mimetype'].to_s.split(';').first.to_s.strip.downcase
    inline = INLINE_TYPES.include?(mime)
    expires_in 1.day, private: true
    send_data data, type: inline ? mime : 'application/octet-stream', disposition: inline ? 'inline' : 'attachment',
                    filename: File.basename(media['fileName'].to_s).presence || "whatsapp-#{id}"
  rescue EvolutionApi::Error => e
    render plain: e.message, status: :bad_gateway
  end

  # Marks the chat read: remembered here first (WhatsappReadMarks), since
  # Evolution's own unread count never drops for reads made through the API,
  # then the read receipts to WhatsApp, so the sender sees blue ticks and the
  # phone clears too.
  def read
    raw = raw_messages(per: 20)
    incoming = raw.reject { |m| m.dig('key', 'fromMe') == true || m.dig('key', 'id').blank? }
    newest = raw.map { |m| m['messageTimestamp'].to_i }.max
    WhatsappReadMarks.mark!(gateway.instance, @jids | raw.filter_map { |m| m.dig('key', 'remoteJid') }, newest) if newest

    keys = incoming.filter_map { |m| receipt_key(m) }.uniq { |k| k[:id] }
    gateway.mark_read(keys)
    head :no_content
  rescue EvolutionApi::Error => e
    render_error(e.message, :service_unavailable)
  end

  # POST lead: the inbox's "Create lead" button, for a chat whose number is
  # not in the CRM. params: phone (international digits), name (WhatsApp's
  # name for them). Makes a Lead only (WhatsappLeadMaker); a number that is
  # already a lead answers with that lead instead. JSON:
  #   { status: 'created' | 'lead', lead: { id:, name:, url: }, message: }
  # The whole inbox only (no one else sees a chat that is not a lead), and
  # only when the company has WhatsApp leads on (WhatsappSetting#leads_on?).
  def make_lead
    return render_error('Only the whole inbox can make leads from chats.', :forbidden) unless inbox_user?

    setting = WhatsappSetting.for(whatsapp_delivery_company)
    return render_error('Creating leads from WhatsApp is turned off under Settings → WhatsApp.', :forbidden) unless setting.leads_on?

    result = WhatsappLeadMaker.call(params[:phone], name: params[:name], setting: setting, via: 'WhatsApp')
    return render_error(result.error, :unprocessable_entity) unless result.lead

    lead = result.lead
    render json: {
      status: result.created? ? 'created' : 'lead',
      lead: { id: lead.id, name: lead.name, url: flattened_lead_path(lead) },
      message: result.created? ? "Lead “#{lead.name}” created." : "+#{WhatsappShare.normalize_phone(params[:phone])} is already the lead “#{lead.name}”."
    }
  end

  # GET templates: the composer's saved replies (WhatsappTemplate), JSON
  #   { templates: [{ id:, title:, body: }], me:, company:, manage_url: }
  # me / company fill {my_name} / {company}; manage_url (admins only) is where
  # they are edited. Anyone who has the dock, lead-only users too: the text is
  # the company's own, and nothing is sent from here.
  def templates
    admin = current_user.super_admin? || current_user.admin? || current_user.developer?
    render json: {
      templates: WhatsappTemplate.for_company(whatsapp_delivery_company).map(&:as_choice),
      me: current_user.name.presence || current_user.email.to_s.split('@').first,
      company: @pos_setting&.brand_name.presence || '',
      manage_url: (whatsapp_connection_path(anchor: 'wa-templates') if admin)
    }
  end

  # GET cloud-templates: an official number's approved Meta templates
  # (WhatsappCloudApi#templates), cached for 10 minutes, JSON
  #   { templates: [{ name:, language:, category:, body:, params: }] }
  # Empty for a QR-linked number, which needs none.
  def cloud_templates
    return render json: { templates: [] } unless dock_number.cloud?

    render json: { templates: cloud_template_list }
  rescue EvolutionApi::Error => e
    render_error(e.message, :service_unavailable)
  end

  # POST cloud-template: sends an approved template (name, language, and
  # params[] for its {{1}}, {{2}}, …) to ?jid= or ?number=, from an official
  # number. The only way to write to someone who has not messaged in the last
  # 24 hours. Answers like #create.
  def send_cloud_template
    return render_error('Templates are only needed on an official number.', :unprocessable_entity) unless dock_number.cloud?

    template = cloud_template_list.find { |t| t[:name] == params[:name].to_s && t[:language] == params[:language].to_s }
    return render_error('That template is not approved (or no longer exists) on Meta.', :unprocessable_entity) unless template

    values = Array(params[:params]).map { |v| v.to_s.squish.first(200) }.first(template[:params])
    if values.size < template[:params] || values.any?(&:blank?)
      return render_error("Fill in all #{template[:params]} blanks of the template.", :unprocessable_entity)
    end

    preview = template[:body].gsub(/\{\{\s*(\d+)\s*\}\}/) { values[Regexp.last_match(1).to_i - 1].to_s }
    jid = target_jid or return
    render json: sent(jid, gateway.send_template(number: jid, name: template[:name], language: template[:language],
                                                 body_params: values, preview: preview))
  rescue EvolutionApi::Error => e
    render_error(e.message, :service_unavailable)
  end

  # ── Voice calls on an official number (WhatsappCall) ──────────────────────
  # The browser carries the audio (WebRTC); these relay its session
  # descriptions to Meta. Incoming calls ring every dock on the number (the
  # whole inbox, or the lead's own agent); the first to answer takes it.
  MAX_SDP = 20_000

  # GET calls/ringing: incoming calls ringing now, for a dock opened mid-ring.
  def ringing_calls
    return render json: { calls: [] } unless dock_number.cloud?

    calls = WhatsappCall.ringing_for(dock_number).to_a.select { |call| can_take_call?(call) }
    render json: { calls: calls.map(&:as_event) }
  end

  # POST calls/:call_id/answer: takes the ringing call for this user and
  # answers { call:, sdp: } with the caller's SDP offer for the browser.
  def answer_call
    call = find_call or return
    return render_error('That call is not one of your leads.', :forbidden) unless can_take_call?(call)
    unless call.status == 'ringing' && call.claim!(current_user.id)
      return render_error(call.answered_by_user_id ? 'Someone else answered this call.' : 'This call has ended.', :conflict)
    end

    render json: { call: call.as_event, sdp: call.offer_sdp }
  end

  # POST calls/:call_id/accept: the browser's SDP answer (params[:sdp]) to Meta,
  # pre_accept then accept. The browser starts sending audio after this.
  def accept_call
    call = find_call or return
    unless call.answered_by_user_id == current_user.id && call.status == 'answering'
      return render_error('This call is no longer waiting for you.', :conflict)
    end
    sdp = valid_sdp or return

    gateway.call_action(call.call_id, 'pre_accept', sdp: sdp)
    gateway.call_action(call.call_id, 'accept', sdp: sdp)
    call.update!(status: 'answered', answered_at: Time.current, offer_sdp: nil)
    call.broadcast('answered')
    render json: { call: call.as_event }
  rescue EvolutionApi::Error => e
    call&.finish!(failed: true, error: e.message)
    render_error(e.message, :service_unavailable)
  end

  # POST calls/:call_id/reject: declines a ringing call.
  def reject_call
    call = find_call or return
    return render_error('That call is not one of your leads.', :forbidden) unless can_take_call?(call)

    if call.open?
      relay_call_end(call, 'reject')
      call.finish!(final: 'rejected')
    end
    render json: { call: call.as_event }
  end

  # POST calls/:call_id/hangup: ends a call this user is on (or, for the whole
  # inbox, any open call on the number).
  def hangup_call
    call = find_call or return
    on_it = [call.answered_by_user_id, call.started_by_user_id].include?(current_user.id)
    return render_error('You are not on this call.', :forbidden) unless on_it || inbox_user?

    if call.open?
      # An incoming call not yet accepted on Meta is declined, not ended.
      not_accepted = call.inbound? && %w[ringing answering].include?(call.status)
      relay_call_end(call, not_accepted ? 'reject' : 'terminate')
      call.finish!(final: ('rejected' if call.inbound? && call.status == 'ringing'))
    end
    render json: { call: call.as_event }
  end

  # POST calls: calls ?jid= / ?number= with the browser's SDP offer
  # (params[:sdp]); { call: }. Meta answers the offer on the calls webhook,
  # broadcast to the dock as answer_sdp.
  def start_call
    return render_error('Calls need an official WhatsApp number.', :unprocessable_entity) unless dock_number.cloud?

    sdp = valid_sdp or return
    jid = target_jid or return
    phone = jid_phone(jid)
    return render_error('This chat has no phone number to call.', :unprocessable_entity) if phone.blank?

    call_id = gateway.start_call(to: phone, sdp: sdp)
    call = WhatsappCall.create!(company: dock_number.company, instance: dock_number.instance,
                                whatsapp_number_id: dock_number.id, call_id: call_id, direction: 'outbound',
                                phone: phone, push_name: params[:name].to_s.squish.first(255).presence,
                                status: 'calling', started_by_user_id: current_user.id)
    call.broadcast('outgoing')
    render json: { call: call.as_event }
  rescue EvolutionApi::Error => e
    render_error(e.message, :service_unavailable)
  end

  # GET call-permission?jid=: whether the customer allows calls, and whether a
  # request can be sent now: { permission: { status:, expires_at:, can_call:,
  # can_request: }, window_open: }.
  def call_permission
    return render_error('Calls need an official WhatsApp number.', :unprocessable_entity) unless dock_number.cloud?

    jid = target_jid or return
    render json: { permission: gateway.call_permission(jid_phone(jid) || jid), window_open: cloud_window([jid]) }
  rescue EvolutionApi::Error => e
    render_error(e.message, :service_unavailable)
  end

  # POST call-permission: sends WhatsApp's "Allow calls" request to ?jid=.
  # Answers like #create.
  def request_call_permission
    return render_error('Calls need an official WhatsApp number.', :unprocessable_entity) unless dock_number.cloud?

    jid = target_jid or return
    brand = @pos_setting&.brand_name.presence
    text = params[:text].to_s.squish.first(500).presence ||
           "#{brand || 'We'} would like to call you on WhatsApp about your enquiry. Please allow calls."
    render json: sent(jid, gateway.request_call_permission(to: jid, text: text))
  rescue EvolutionApi::Error => e
    render_error(e.message, :service_unavailable)
  end

  private

  def find_call
    call = WhatsappCall.find_by(call_id: params[:call_id].to_s, instance: dock_number.instance)
    return call if call

    render_error('That call was not found.', :not_found)
    nil
  end

  # The whole inbox takes any call; anyone else only their own leads'.
  def can_take_call?(call)
    inbox_user? || (call.phone.present? && lead_number(call.phone).present?)
  end

  def valid_sdp
    sdp = params[:sdp].to_s
    return sdp if sdp.start_with?('v=0') && sdp.length <= MAX_SDP

    render_error('The browser did not produce a usable call setup. Reload the page and try again.', :unprocessable_entity)
    nil
  end

  # Tells Meta the call is over. A call Meta already ended answers an error,
  # which changes nothing here.
  def relay_call_end(call, action)
    gateway.call_action(call.call_id, action)
  rescue EvolutionApi::Error => e
    Rails.logger.info("[WhatsappCall] #{call.call_id} #{action}: #{e.message}")
  end

  def cloud_template_list
    Rails.cache.fetch("whatsapp-cloud-templates/#{dock_number.instance}", expires_in: 10.minutes) { gateway.templates }
  end

  # For an official number: whether the customer wrote within the last 24
  # hours, so free text can be sent (else only a template). nil otherwise.
  def cloud_window(jids)
    return unless dock_number.cloud?

    WhatsappMessage.where(instance: dock_number.instance, remote_jid: jids, from_me: false)
                   .where(sent_at: 24.hours.ago..).exists?
  end

  # The chat a message goes to: ?jid=, or a new chat with ?number= typed into
  # the dock's search box (or a lead's, without the whole inbox). Renders the
  # error and returns nil when neither works.
  def target_jid
    jid = params[:jid].to_s
    if jid.present?
      unless jid.match?(WhatsappInbox::JID)
        render_error('That chat was not found.', :unprocessable_entity)
        return
      end
      return jid if inbox_user? || lead_number(jid_phone(jid))

      render_error('That chat is not one of your leads.', :forbidden)
      return
    end

    # Each error branch returns nil explicitly: render_error's own (truthy)
    # result would read as a jid, and the caller would render a second time.
    number = WhatsappShare.normalize_phone(params[:number])
    if number.present? && !inbox_user? && !lead_number(number)
      render_error('That number is not one of your leads.', :forbidden)
      nil
    elsif number.blank?
      render_error('Enter a mobile number to message.', :unprocessable_entity)
      nil
    elsif gateway.on_whatsapp?(number) == false
      render_error("+#{number} is not on WhatsApp.", :unprocessable_entity)
      nil
    else
      "#{number}@s.whatsapp.net"
    end
  end

  # What a send answers: { jid:, sent_jid:, id: }. sent_jid is the address
  # Evolution filed the message under, which is not always jid: a message to
  # a private LID whose phone Evolution knows goes to (and is saved under) the
  # phone. The dock then reads that address too, and the LID's phone is
  # remembered so the next chat list merges the two.
  def sent(jid, message)
    sent_jid = message.dig('key', 'remoteJid').to_s
    sent_jid = nil unless sent_jid.match?(WhatsappInbox::JID)
    phone = WhatsappInbox.phone_of(sent_jid)
    Rails.cache.write(lid_cache_key(jid), phone, expires_in: 30.days) if jid.end_with?('@lid') && phone
    keep_messages(message, phone: phone || jid_phone(jid), sent_by: current_user.id)
    { jid: jid, sent_jid: sent_jid, id: message.dig('key', 'id') }
  end

  # Saves messages the dock read or sent into the app's copy (WhatsappMessage).
  # Never fails the request: the copy is a record, not the dock's job.
  def keep_messages(raw, phone: nil, sent_by: nil)
    WhatsappMessage.store(dock_number, raw, phone: phone, sent_by: sent_by)
  rescue StandardError => e
    Rails.logger.warn("[WhatsappMessage] not saved: #{e.class}: #{e.message}")
  end

  # Where the dock listens for this company's new messages (WhatsappLive):
  # { url: '/cable', ticket: } once the gateway's webhook points here, or nil
  # when live updates are not set up on this server.
  # With number, the ticket hears that chat only.
  def live(number = nil)
    return unless WhatsappLive.ensure_webhook(gateway)

    { url: ActionCable.server.config.mount_path || '/cable', ticket: WhatsappLive.ticket(gateway.instance, phone: number) }
  end

  def lid_cache_key(lid)
    "whatsapp-lid/#{gateway.instance}/#{lid}"
  end

  def gateway
    @gateway ||= dock_number.gateway
  end

  # The number the dock reads and sends from: the user's own
  # (WhatsappNumber.pick_for), or for the whole inbox whichever ?wa_number=
  # names, so a super admin can go through each of the company's numbers.
  def dock_number
    @dock_number ||= whatsapp_number(params[:wa_number], choose_any: inbox_user?)
  end

  # For index: { number: { id:, label: } }, plus for the whole inbox with more
  # than one number, numbers: [{ id:, label:, phone:, linked: }] for the dock's
  # switcher. One gateway call covers every number's state.
  def number_choice
    # cloud: an official number, whose composer needs a template outside the
    # 24-hour window (#messages' cloud.window_open).
    choice = { number: { id: dock_number.id, label: dock_number.label, cloud: dock_number.cloud? } }
    return choice unless inbox_user? && whatsapp_numbers.size > 1

    states = begin
      EvolutionApi.cached_instances
    rescue EvolutionApi::Error
      {}
    end
    # A phone only for a linked number: Evolution keeps an instance's last
    # owner after it is logged out, so an unlinked number would otherwise
    # still show the phone it used to be.
    choice.merge(numbers: whatsapp_numbers.map do |n|
      info = n.cloud? ? { state: 'open', phone: n.phone } : states[n.instance]
      linked = info&.dig(:state) == 'open'
      { id: n.id, label: n.label, phone: (info&.dig(:phone) || n.phone if linked), linked: linked }
    end)
  end

  def inbox_user?
    self.class.allowed?(current_user)
  end

  # Without the whole inbox, ?jid= must be one of the user's leads; the chat's
  # other addresses are kept only when they are known to be the same number.
  def require_lead_chat
    number = lead_number(jid_phone(@jid))
    return render_error('That chat is not one of your leads.', :forbidden) unless number

    @jids = @jids.select { |jid| jid_phone(jid) == number }
  end

  # The number, in international digits, when raw is the mobile of one of
  # current_user's leads; nil otherwise. Cached briefly: each message load and
  # send asks again.
  def lead_number(raw)
    number = WhatsappShare.normalize_phone(raw)
    return if number.blank? || number.length < 10

    key = "whatsapp-lead-number/#{whatsapp_delivery_company}/#{current_user.id}/#{number}"
    found = Rails.cache.fetch(key, expires_in: 5.minutes) do
      # LIKE, not =: a contact's mobile can hold two numbers ("0300…, 0321…").
      Contact.where(contactable_type: 'Lead', contactable_id: get_leads_scope_for_role.select(:id))
             .where("#{WhatsappInbox::CRM_DIGITS_SQL} LIKE ?", "%#{number.last(10)}%").exists?
    end
    number if found
  end

  # The LIDs the chat list tied to number, including those matched through
  # Evolution's contacts only (WhatsappInbox.contact_lid_phones), which
  # lid_phones would never find. Stored where jid_phone looks, so a lead-only
  # dock may read the messages filed under them.
  def remember_lid_phones(chats, number)
    chats.flat_map { |chat| chat[:jids] }.select { |jid| jid.to_s.end_with?('@lid') }.each do |lid|
      Rails.cache.write(lid_cache_key(lid), number, expires_in: 30.days)
    end
  end

  # A chat address's phone: its own digits, or for a private LID the phone
  # Evolution knows for it (cached, see lid_phones).
  def jid_phone(jid)
    WhatsappInbox.phone_of(jid) || (lid_phones([jid])[jid] if jid.to_s.end_with?('@lid'))
  end

  # ?jid= plus up to three ?alt[]= addresses of the same chat (WhatsappInbox.chats
  # :jids); messages filed under any of them belong to the conversation.
  def require_jid
    @jid = params[:jid].to_s
    @jids = ([@jid] + Array(params[:alt]).map(&:to_s).first(3)).uniq
    render_error('That chat was not found.', :unprocessable_entity) unless @jids.all? { |j| j.match?(WhatsappInbox::JID) }
  end

  # A read receipt's key. Evolution sends receipts only to phone and group
  # addresses and silently drops private LIDs, so a message filed under a LID
  # is acknowledged at the sender's phone (key.remoteJidAlt) when it is known.
  def receipt_key(message)
    jid = message.dig('key', 'remoteJid').to_s.presence || @jid
    alt = message.dig('key', 'remoteJidAlt').to_s
    jid = alt if jid.end_with?('@lid') && WhatsappInbox.phone_of(alt)
    return if jid.end_with?('@lid')

    { remoteJid: jid, fromMe: false, id: message.dig('key', 'id') }
  end

  # Evolution's unread counts, corrected for what the dock has read
  # (WhatsappReadMarks): a chat read up to its last message has none; one with
  # messages since has only those, counted from its latest messages (a few
  # chats per load at most, as each costs a gateway call).
  RECOUNT_LIMIT = 5

  def apply_read_marks(chats)
    marks = WhatsappReadMarks.for(gateway.instance)
    return chats if marks.empty?

    recounted = 0
    chats.each do |chat|
      next unless chat[:unread].to_i.positive?

      read_until = WhatsappReadMarks.read_until(marks, chat[:jids])
      next unless read_until

      last_at = Time.zone.parse(chat[:at].to_s)&.to_i
      if last_at && last_at <= read_until
        chat[:unread] = 0
      elsif recounted < RECOUNT_LIMIT
        recounted += 1
        newer = chat[:jids].flat_map { |jid| gateway.messages(jid, per: 20) }.uniq { |m| m.dig('key', 'id') }
                           .count { |m| m.dig('key', 'fromMe') != true && m['messageTimestamp'].to_i > read_until }
        chat[:unread] = [chat[:unread], newer].min
      end
    end
    chats
  end

  # A lead's WhatsApp numbers in international digits, from every phone field
  # of its contact. A field can hold two numbers ("0300…, 0321…").
  # fields: the composer sends to mobile numbers only, the ones the send
  # check (lead_number) matches.
  def lead_phones(lead, fields: %i[mobile office home])
    c = lead.contact
    return [] unless c

    fields.map { |f| c.public_send(f) }.flat_map { |field| field.to_s.split(%r{[,/;]|\bor\b}) }
                                .filter_map { |part| WhatsappShare.normalize_phone(part) }
                                .select { |n| n.length >= 10 }.uniq.first(3)
  end

  # The company's numbers that are linked now. One gateway call for all of
  # them (EvolutionApi.cached_instances); if that fails, each number is asked
  # on its own.
  # Official (cloud) numbers are always linked: they live on Meta.
  def linked_numbers
    @linked_numbers ||= begin
      states = EvolutionApi.configured? ? EvolutionApi.cached_instances : {}
      whatsapp_numbers.select { |n| n.cloud? || states.dig(n.instance, :state) == 'open' }
    rescue EvolutionApi::Error
      whatsapp_numbers.select do |n|
        n.gateway.state == 'open'
      rescue EvolutionApi::Error
        false
      end
    end
  end

  # Whether the dock's number can be reached at all: an official number
  # always (Meta), a QR-linked one only with Evolution set up on this server.
  def gateway_available?
    dock_number.cloud? || EvolutionApi.configured?
  end

  # For the lead card's composer: { from: { id:, label:, phone: }, choices: }
  # when this user can send now, else { reason: }. Everyone sends from their
  # own number (WhatsappNumber.pick_for), as in the dock; the whole inbox may
  # pick any linked one (choices, sent back as ?wa_number=).
  def send_options(gateway_state)
    return { reason: 'WhatsApp is not set up on this server.' } if gateway_state == 'not_configured'

    own = WhatsappNumber.pick_for(whatsapp_numbers, current_user)
    choices = inbox_user? ? linked_numbers : linked_numbers.select { |n| n.id == own&.id }
    if choices.empty?
      return { reason: own ? "Your WhatsApp number “#{own.label}” is not linked. Link it under Settings → WhatsApp." : 'No WhatsApp number is linked.' }
    end

    to = lead_phones(@lead, fields: %i[mobile])
    return { reason: 'This lead has no mobile number to message.' } if to.empty?

    from = choices.find { |n| n.id == own&.id } || choices.first
    shape = ->(n) { { id: n.id, label: n.label, phone: n.phone } }
    { from: shape.call(from), choices: choices.map(&shape), to: to }
  end

  # Queues the saving of the newest messages with phones from each linked
  # number into WhatsappMessage (WhatsappHistoryJob), and notes in reply
  # whether one is still running and what the last one could not read.
  # Returns the gateway's state for the card: 'open', 'not_configured' or
  # 'close'.
  def top_up_history(phones, since, reply)
    return 'not_configured' unless EvolutionApi.configured? || whatsapp_numbers.any?(&:cloud?)

    linked = linked_numbers
    return 'close' if linked.empty?

    # Official numbers have nothing to top up from: their history is the
    # app's own copy, filled by the webhook as it happens.
    pairs = linked.reject(&:cloud?).product(phones)
    return 'open' if pairs.empty?

    WhatsappHistoryJob.queue_for(pairs, since)
    reply[:syncing] = WhatsappHistoryJob.running?(pairs)
    reply[:errors].concat(WhatsappHistoryJob.errors(pairs))
    'open'
  end

  def raw_messages(per: MESSAGES)
    @jids.flat_map { |jid| gateway.messages(jid, per: per) }
  end

  # The phones of the chats' private LIDs. A phone once learnt stays for a
  # month; a miss is asked again after 15 minutes, as Evolution learns phones
  # from new messages.
  def lid_phones(lids)
    return {} if lids.empty?

    keys = lids.to_h { |lid| [lid, lid_cache_key(lid)] }
    cached = Rails.cache.read_multi(*keys.values)
    found = keys.filter_map { |lid, k| [lid, cached[k]] if cached.key?(k) }.to_h
    missing = lids - found.keys
    if missing.any?
      fresh = gateway.lid_phones(missing)
      missing.each do |lid|
        Rails.cache.write(keys[lid], fresh[lid] || '', expires_in: fresh[lid] ? 30.days : 15.minutes)
        found[lid] = fresh[lid] || ''
      end
    end
    found.reject { |_, phone| phone.blank? }
  rescue EvolutionApi::Error
    {}
  end

  # CRM names for the chats' phones, cached briefly: the list is polled.
  def crm_names(raw, phones)
    numbers = raw.filter_map { |r| WhatsappInbox.phone_for(r, phones) }.uniq.sort
    return {} if numbers.empty?

    # The version moves on when a lead is made from a chat (WhatsappLeadMaker.crm_changed!).
    version = WhatsappLeadMaker.crm_version(whatsapp_delivery_company)
    Rails.cache.fetch("whatsapp-crm-names/#{whatsapp_delivery_company}/v#{version}/#{Digest::SHA1.hexdigest(numbers.join(','))}",
                      expires_in: 5.minutes) { WhatsappInbox.crm_names(numbers) }
  end

  # Names change rarely and the list is polled, so the contacts are cached.
  # A failed lookup only costs the names, not the chat list.
  def contacts
    Rails.cache.fetch("whatsapp-contacts/#{gateway.instance}", expires_in: 10.minutes) do
      gateway.contacts.map { |c| c.slice('remoteJid', 'pushName', 'profilePicUrl') }
    end
  rescue EvolutionApi::Error
    []
  end

  def render_error(message, status)
    render json: { error: message }, status: status
  end

  # The whole inbox. Also gates the leads page's WhatsApp button and the dock's
  # chat list (whatsapp_chats/_dock lead_only:), so the two agree.
  def self.allowed?(user)
    user.present? && (user.super_admin? || user.developer?)
  end
end
