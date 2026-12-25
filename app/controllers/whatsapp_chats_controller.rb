# frozen_string_literal: true

# The WhatsApp chat dock (shared/_whatsapp_chat_dock): one of the company's
# linked WhatsApp numbers (WhatsappNumber) as a Messenger-style panel, opened
# from the WhatsApp button on the leads page. That is the user's own number
# (WhatsappNumber.pick_for); the whole inbox can switch with ?wa_number= on
# every request.
#
#   GET  inbox     HTML: Inbox → WhatsApp, the same dock laid out as a full
#                  page (whatsapp_chats/inbox); ?number= opens that chat.
#                  The whole inbox only (#inbox_user?)
#   GET  index     JSON { state:, live:, chats: [...], number:, numbers: }; state
#                  other than 'open' means not linked, and the dock shows how
#                  to link it; live is the ActionCable ticket for new messages
#                  (WhatsappLive); number is the one shown, numbers the
#                  switcher's choices (see #number_choice).
#                  ?wa_number=all: every linked number's chats in one list
#                  (see #merged_index)
#   GET  live_ticket  JSON { live: } only, for a closed dock (see #live_ticket)
#   GET  lookup    JSON { crm:, came_in_on:, lead: } for ?number=: whether it
#                  is in the CRM, the company number it first wrote to, and
#                  the user's lead with that number (#lookup)
#   GET  messages  JSON { messages: [...] } for ?jid= (and its ?alt[]=
#                  addresses, see WhatsappInbox.chats), oldest first; an
#                  outgoing message sent from the app names its user (sent_by)
#   POST create    sends params[:text] to ?jid= or ?number=; JSON { jid:, sent_jid:, id: }
#                  (a group's params[:mentions] are the members it @mentions)
#   GET  participants  JSON { participants: [...] }: a group's members, for the
#                  composer's @mention picker and the contact panel (#participants)
#   GET  common_groups  JSON { groups: [...], reading: }: the groups a contact
#                  and the number are both in, for the contact panel
#   POST media     sends a photo or PDF (params[:file], caption params[:text]);
#                  JSON as for create
#   POST voice     sends a voice note recorded in the browser (params[:file],
#                  see #voice); JSON as for create
#   stickers, sticker  the company's stickers, and sending one (WhatsappStickerSending)
#   GET  file/:id  a message's photo / PDF / other file, downloaded via Evolution
#   POST edit      changes the text of one of our own messages (#edit)
#   POST unsend    deletes one of our own messages for everyone (#unsend)
#   POST forward   sends a message on to another chat of the number (#forward)
#   GET  search    JSON { chats: [...], contacts: [...] }: every chat whose name
#                  or number has ?q=, however old, and people with none (#search)
#   GET  search/messages  messages by their text (WhatsappMessageSearch)
#   POST read      marks ?jid='s latest incoming messages read on the phone
#   POST archive   archives / unarchives ?jid= in the dock and on the phone (#archive)
#   POST pin       pins ?jid= to the top of the user's list, or unpins it (#pin)
#   GET  groups    JSON { groups: [...] }: every group the number is in (#groups)
#   GET  labelled  JSON { chats: [...], more: }: every chat with the label
#                  ?name=, however old, in rounds (#labelled)
#   POST label     puts a WhatsApp Business label on ?jid= or takes it off (#label)
#   POST lead      "Create lead" for a chat whose number is not in the CRM
#                  (#make_lead; Settings → WhatsApp turns it on)
#   GET/POST/PATCH/DELETE scheduled  messages to send later (WhatsappScheduling)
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
# Who sees which chats:
#   * super admins and developers (.allowed?): every chat on every one of the
#     company's numbers, a switcher between them and "All numbers"; everyone
#     too, once Settings → WhatsApp has "Everyone sees every chat" on
#   * a user assigned to a number on Settings → WhatsApp (.own_number): every
#     chat on that number, and no other number
#   * everyone else: one lead's chat at a time, opened from that lead's row:
#     index needs ?number=, and every chat must be the number of one of their
#     own leads (the leads page's scope, get_leads_scope_for_role).
# #inbox_user? is the first two (a whole number's chat list), #all_inboxes?
# the first only.
# Messages go out one per click; nothing here sends to more than one chat
# (bulk sending gets a number banned).
class WhatsappChatsController < ApplicationController
  include V2::Concerns::LeadsDashboardStats
  include WhatsappScheduling
  include WhatsappStickerSending
  include WhatsappMessageSearch
  include WhatsappOlderMessages

  before_action :require_jid, only: %i[messages ask_older older_answer read archive pin label participants]
  before_action :require_lead_chat, only: %i[messages ask_older older_answer read], unless: :inbox_user?

  MAX_TEXT = 4000
  MESSAGES = 40
  # WhatsApp's own limit for photos is 16 MB; PDFs are kept to the same so a
  # send fits in one web request.
  MAX_FILE = 16.megabytes
  # What #file lets the browser open rather than download (audio: voice
  # notes play in the thread; video plays in its own tab).
  INLINE_TYPES = %w[
    image/jpeg image/png image/webp image/gif application/pdf
    audio/ogg audio/mpeg audio/mp4 audio/aac audio/webm audio/amr
    video/mp4 video/webm video/3gpp
  ].freeze
  MEDIA_TYPES = {
    'image/jpeg' => 'image', 'image/png' => 'image', 'image/webp' => 'image',
    'application/pdf' => 'document'
  }.freeze

  # The page itself holds no chats: the dock fetches them from #index, so a
  # gateway that is down or unlinked shows in the page, not as an error here.
  def inbox
    unless inbox_user?
      return redirect_to(root_path, alert: 'You are not assigned to a WhatsApp number. Ask a super admin to add you to one under Settings → WhatsApp.')
    end

    @open_number = WhatsappShare.normalize_phone(params[:number]).presence
    @open_name = params[:name].to_s.strip.first(80).presence
  end

  # GET live: JSON { live: } -- just the ActionCable ticket, so a closed dock
  # can hear new messages (and ring) without fetching the whole chat list from
  # the gateway on every page load. The whole inbox only; live is null when
  # live updates are not set up. WhatsappLive.ensure_webhook is cached.
  def live_ticket
    return render_error('Only the whole inbox has a live feed.', :forbidden) unless inbox_user?
    return render json: { live: merged_live(linked_numbers) } if all_numbers?
    return render json: { live: nil } unless gateway_available?

    render json: { live: live }
  rescue EvolutionApi::Error => e
    render_error(e.message, :service_unavailable)
  end

  # Without the whole inbox: ?number= (one of the user's leads), and the list
  # holds that number's chat only, if it has one yet.
  #
  # ?page=2, 3, …: the whole inbox's older chats (WhatsappChatList.page), as
  # the dock's list is scrolled down: { state:, page:, more:, chats: } only.
  # more: whether there may be older chats still; page 1 says it too.
  #
  # ?check=1: from a dock asking again on its own (its liveCheck); the list is
  # then never more than a minute old (#list_age).
  MAX_LIST_PAGE = 100

  def index
    return merged_index if all_numbers?

    unless inbox_user?
      number = lead_number(params[:number])
      return render_error('That number is not one of your leads.', :forbidden) unless number
    end
    return render json: { state: 'not_configured' } unless gateway_available?

    state = gateway.state || 'close'
    return render json: { state: state, **number_choice } unless state == 'open'
    return render json: older_chats if !number && list_page > 1

    # The whole inbox's list also has the user's pinned chats, however old.
    raw = WhatsappChatList.page(gateway, 1, max_age: list_age)
    WhatsappChatList.warm(gateway) unless number
    chats = number ? dock_chats(raw) : dock_chats(with_pinned_raw(raw))
    if number
      chats = chats.select { |chat| chat[:phone] == number }
      remember_lid_phones(chats, number)
    end
    chats = mark_archived(apply_read_marks(chats))
    # Labels are for the whole inbox's list; a lead-only dock has none.
    chats = with_labels(chats) unless number
    render json: { state: state, live: live(number), chats: chats, quiet: quiet_notice,
                   labels: (number ? [] : label_catalog), page: 1,
                   more: !number && WhatsappChatList.more?(raw, 1), **number_choice }
  rescue EvolutionApi::Error => e
    render_error(e.message, :service_unavailable)
  end

  # GET messages?jid=[&page=]: the thread, MESSAGES at a time per address,
  # newest first by page (page 1 the newest; the dock asks for page 2, 3, …
  # as "Load earlier messages" is used). more: true while a page came back
  # full, so there may be older ones. Every page is saved (WhatsappMessage).
  # phone_history: whether the phone can be asked for what came before the
  # last page (#ask_older).
  #
  # ?through=<unix time>: every page back to that time in one reply, to open a
  # message the search found; page then says how many pages that was
  # (#thread_through).
  MAX_PAGE = 200

  def messages
    page = params[:page].to_i.clamp(1, MAX_PAGE)
    full = MESSAGES
    if params[:through].to_i.positive?
      page, pages, jids = thread_through(params[:through].to_i)
      full = page * MESSAGES
    else
      pages, jids = thread_pages(page)
    end
    raw = pages.flatten(1)
    unless dock_number.cloud?
      WhatsappMentions.remember(gateway.instance, raw)
      remember_album_items(raw)
    end
    keep_messages(raw, phone: jid_phone(@jid))
    # jids: every address the thread was read from, so the dock matches live
    # messages filed under any of them.
    reply = { jid: @jid, jids: jids, page: page, more: pages.any? { |list| list.size >= full },
              phone_history: WhatsappPhoneHistory.available?(dock_number),
              messages: mark_late(with_own_changes(with_senders(WhatsappInbox.messages(raw, own_jids: own_jids,
                                                                                              people: people_labels(raw))))) }
    # An official number: { window_open: } (see cloud_window).
    reply[:cloud] = { window_open: cloud_window(@jids) } if dock_number.cloud?
    render json: reply
  rescue EvolutionApi::Error => e
    render_error(e.message, :service_unavailable)
  end

  # GET lookup?number=: what the dock needs before opening a chat by number
  # (a lead row's WhatsApp button, the inbox's ?number=), which may not be in
  # the list it has loaded, and its contact panel:
  #   { crm: true/false, came_in_on: { id:, label:, phone: } or null,
  #     lead: { id:, name:, url: } or null }
  # crm: a lead, customer or supplier has the number (the list's own test,
  # WhatsappInbox.crm_names). came_in_on: the company number the customer
  # first wrote to (WhatsappNumber.came_in_on), for whoever may read the chat
  # there: a super admin, or anyone whose lead it is (see #lead_origin_number).
  def lookup
    phone = WhatsappShare.normalize_phone(params[:number])
    return render json: { crm: false, came_in_on: nil, lead: nil } if phone.blank? || phone.length < 10

    crm = WhatsappInbox.crm_names([phone]).key?(phone.last(10))
    origin = came_in_on([phone]) if all_inboxes? || lead_number(phone)
    render json: { crm: crm, came_in_on: (number_shape(origin) if origin), lead: lead_for(phone) }
  end

  # GET participants?jid=: a group's members, for the composer's @mention
  # picker and the contact panel. JSON { participants: [{ jid:, phone:, name:,
  # admin: }] }, our own number left out, admins first, then by name. jid is
  # the address WhatsApp mentions them by (a private LID in most groups now);
  # name as the thread names them (WhatsappMentions.labels: CRM name, else
  # +phone, else ~their WhatsApp name), nil when nothing is known. Each LID's
  # phone is kept where the thread's mention naming reads it. Cached briefly:
  # the picker asks on every "@". The whole inbox only.
  PARTICIPANTS_TTL = 10.minutes

  def participants
    return render_error('Only the whole inbox has groups.', :forbidden) unless inbox_user?
    return render_error('That chat is not a group.', :unprocessable_entity) unless @jid.end_with?('@g.us')
    return render json: { participants: [] } if dock_number.cloud?

    raw = WhatsappCache.store.fetch("whatsapp-participants/#{gateway.instance}/#{@jid}", expires_in: PARTICIPANTS_TTL) do
      gateway.participants(@jid).map { |p| p.slice('id', 'phoneNumber', 'admin', 'name') }
    end
    render json: { participants: participant_list(raw) }
  rescue EvolutionApi::Error => e
    render_error(e.message, :service_unavailable)
  end

  # GET common-groups?number=&jid=[&alt[]=]: the groups this person and the
  # dock's number are both in, for the contact panel. JSON { groups: [...],
  # reading: }, groups as in #groups. Never waits on the gateway: it answers
  # from the member lists kept last (WhatsappGroupMembers) and has old ones
  # read again in the background. reading: true while that runs (groups is
  # empty the first time); the panel asks again. The whole inbox only.
  def common_groups
    return render_error('Only the whole inbox has groups.', :forbidden) unless inbox_user?
    return render json: { groups: [], reading: false } if dock_number.cloud? || !gateway_available?

    people = common_group_addresses
    # Our own number is in every one of its groups.
    return render json: { groups: [], reading: false } if people.empty? || people.intersect?(own_jids)

    instance = dock_number.instance
    WhatsappGroupMembers.refresh(dock_number)
    # Before the lists: a read that ends in between then shows on the next ask.
    reading = WhatsappGroupMembers.reading?(instance)
    kept = WhatsappGroupMembers.kept(instance)
    if kept.nil? && !reading
      return render_error(WhatsappGroupMembers.error(instance) || 'Try again in a minute.', :service_unavailable)
    end

    shared = kept ? WhatsappGroupMembers.shared(kept, people) : []
    render json: { groups: with_labels(mark_archived(WhatsappInbox.groups(shared))), reading: reading }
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
  #     came_in_on: { id:, label:, phone: } or null (WhatsappNumber.came_in_on),
  #     send: { from:, choices:, to: [phones] } or { reason: },
  #     since:, truncated:, syncing:, errors: [] }
  # state other than 'open' (no phone on the lead, nothing saved and no
  # gateway) says why there is nothing. Read-only, and only for a lead in the
  # user's own scope (the leads page's, get_leads_scope_for_role) -- including
  # numbers the user cannot send from, since the point is to see who already
  # talked to them.
  HISTORY_WINDOW = 1.year
  HISTORY_MAX = 1000 # returned, newest kept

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
    @came_in_on = came_in_on(phones)
    reply[:came_in_on] = (number_shape(@came_in_on) if @came_in_on)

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

    late = late_rows(rows, numbers)
    reply[:messages] = rows.map do |row|
      number = numbers[row.whatsapp_number_id]
      row.as_message.merge(
        late: (true if late.include?(row.id)),
        number_id: row.whatsapp_number_id,
        sent_by: (user_names[row.sent_by_user_id] if row.sent_by_user_id),
        file_url: (if row.media && number && (all_inboxes? || number.id == own&.id || number.id == @came_in_on&.id)
                     whatsapp_chat_file_path(row.message_id, wa_number: number.id, number: row.phone.presence)
                   end)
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
    mentioned = mentions_for(jid, text)
    options = mentioned ? { mentioned: mentioned } : {}
    render json: sent(jid, gateway.send_text(number: jid, text: text, quoted: quoted_for(jid), **options))
  rescue EvolutionApi::Error => e
    render_error(e.message, :service_unavailable)
  end

  # POST reaction { jid:, id:, from_me:, participant:, emoji: }: reacts to a
  # message as the phone would; a blank emoji takes our reaction back.
  # Official numbers' reactions are not kept here, so they are not offered.
  MAX_EMOJI = 16

  def react
    return render_error('Reactions are not available on this number yet.', :unprocessable_entity) if dock_number.cloud?

    emoji = params[:emoji].to_s.strip
    return render_error('That is not a reaction.', :unprocessable_entity) if emoji.length > MAX_EMOJI || emoji.match?(/[[:alnum:]]/)

    key = message_key(params) or return render_error('That message was not found.', :unprocessable_entity)
    jid = target_jid or return
    gateway.react(key.merge(remoteJid: jid), emoji)
    render json: { ok: true, id: key[:id], emoji: emoji }
  rescue EvolutionApi::Error => e
    render_error(e.message, :service_unavailable)
  end

  # POST edit { jid:, id:, text:, ts: }: changes the text of one of our own
  # messages (or a photo's or video's caption) on the phone and the other
  # side, as Edit on the phone. WhatsApp applies an edit only within
  # EDIT_WINDOW of sending; the message's time is the app's own copy's
  # (WhatsappMessage, saved whenever the thread is read), else ts: from the
  # dock. The new text is remembered (#remember_change): Evolution often
  # cannot read back an edit it sent (WhatsappInbox.edits), and it moves the
  # edited message to the time of the edit. JSON { ok:, id:, text: }.
  EDIT_WINDOW = 15.minutes

  def edit
    return render_error('Messages on this number cannot be edited.', :unprocessable_entity) if dock_number.cloud?

    text = params[:text].to_s.strip
    return render_error('Type the new text first.', :unprocessable_entity) if text.blank?
    return render_error("Messages can be at most #{MAX_TEXT} characters.", :unprocessable_entity) if text.length > MAX_TEXT

    key = message_key(params.merge(from_me: true)) or return render_error('That message was not found.', :unprocessable_entity)
    row = own_message(key[:id])
    return render_error('Only your own messages can be edited.', :forbidden) if row && !row[:from_me]

    sent_at = message_time(row)
    if sent_at && sent_at < EDIT_WINDOW.ago
      return render_error('WhatsApp lets a message be edited for 15 minutes after it is sent.', :unprocessable_entity)
    end

    jid = target_jid or return
    gateway.edit_message(key.merge(remoteJid: message_jid(jid, row)), text)
    remember_change(key[:id], text: text, ts: sent_at.to_i)
    # The lead page's history card reads the app's copy.
    if row
      WhatsappMessage.where(instance: dock_number.instance, message_id: key[:id])
                     .update_all(body: [CAPTION_MARKS[row[:kind].to_s], text].compact.join(' '))
    end
    render json: { ok: true, id: key[:id], text: text }
  rescue EvolutionApi::Error => e
    message = e.message.include?('not compatible') ? 'Only a text, or a photo’s or video’s caption, can be edited.' : e.message
    render_error(message, :service_unavailable)
  end

  # POST unsend { jid:, id:, participant: }: "Delete for everyone" on one of
  # our own messages, as on the phone, within DELETE_WINDOW of sending
  # (WhatsApp's own limit). The bubble stays in the dock, marked Deleted, as
  # for a message deleted on the phone. JSON { ok:, id: }.
  DELETE_WINDOW = 60.hours

  def unsend
    return render_error('Messages on this number cannot be deleted.', :unprocessable_entity) if dock_number.cloud?

    key = message_key(params.merge(from_me: true)) or return render_error('That message was not found.', :unprocessable_entity)
    row = own_message(key[:id])
    return render_error('Only your own messages can be deleted for everyone.', :forbidden) if row && !row[:from_me]

    sent_at = message_time(row)
    if sent_at && sent_at < DELETE_WINDOW.ago
      return render_error('WhatsApp lets a message be deleted for everyone for about two days after it is sent.',
                          :unprocessable_entity)
    end

    jid = target_jid or return
    gateway.delete_message(key.merge(remoteJid: message_jid(jid, row)))
    remember_change(key[:id], deleted: true)
    render json: { ok: true, id: key[:id] }
  rescue EvolutionApi::Error => e
    render_error(e.message, :service_unavailable)
  end

  # POST forward { id:, kind:, text:, jid: (or number:) }: sends a message of
  # this number's to another of its chats, as Forward on the phone, to one
  # chat per click (see the class comment on bulk sending). A text goes out
  # as text; a photo, video, document, voice note or sticker is downloaded
  # from WhatsApp (as #file does) and sent again, with its caption.
  # kind: the message's, as the dock has it (WhatsappInbox.media_kind; none
  # for a text). It arrives as a new message: Evolution cannot mark it
  # "Forwarded". JSON as for create. The whole inbox only.
  FORWARD_KINDS = %w[image video document audio sticker].freeze

  def forward
    return render_error('Only the whole inbox can forward messages.', :forbidden) unless inbox_user?

    key = message_key(params) or return render_error('That message was not found.', :unprocessable_entity)
    kind = params[:kind].to_s.presence
    return render_error('That kind of message cannot be forwarded.', :unprocessable_entity) if kind && !FORWARD_KINDS.include?(kind)

    text = params[:text].to_s.strip
    return render_error('That message has no text to forward.', :unprocessable_entity) if !kind && text.blank?
    return render_error("Messages can be at most #{MAX_TEXT} characters.", :unprocessable_entity) if text.length > MAX_TEXT

    media = forward_media(key[:id]) if kind
    return if kind && !media

    jid = target_jid or return
    message = kind ? send_forwarded(jid, kind, media, text) : gateway.send_text(number: jid, text: text)
    result = sent(jid, message)
    keep_sent(result, data: media[:data], mime: media[:mime], name: media[:name], kind: kind) if kind && kind != 'audio'
    keep_sent(result) if kind == 'audio'
    render json: result
  rescue EvolutionApi::Error => e
    render_error(e.message, :service_unavailable)
  end

  # GET search?q=: JSON { chats: [...], contacts: [...] }, the number's chats
  # whose name or number has q, from every chat it has (WhatsappChatList.every) -- the
  # list holds only the latest ones, so the dock's own filter never found an
  # older chat. Matched on what the list shows a chat as: its WhatsApp name,
  # its contact's, a group's subject, its phone, and the name of the lead,
  # customer or supplier with that phone. ?wa_number=all: each linked
  # number's, tagged as in #merged_index. contacts: people named (or numbered)
  # so with no chat there (WhatsappMessageSearch#contacts_found). The whole
  # inbox only.
  MIN_SEARCH = 2
  MAX_FOUND = 40

  def search
    return render_error('Only the whole inbox can search chats.', :forbidden) unless inbox_user?

    term = params[:q].to_s.strip.first(80)
    return render json: { chats: [], contacts: [] } if term.length < MIN_SEARCH
    return render json: all_numbers_search(term) if all_numbers?
    return render json: { chats: [], contacts: [] } unless gateway_available?

    render json: number_search(term)
  rescue EvolutionApi::Error => e
    render_error(e.message, :service_unavailable)
  end

  # POST media: a photo or PDF (params[:file]) with an optional caption
  # (params[:text]) to ?jid= or ?number=, as a reply when params[:quote] names
  # a message (#quoted_for). The type is read from the file's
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
    data = file.read
    result = sent(jid, gateway.send_media(number: jid, data: data, mimetype: mime, file_name: name,
                                          caption: caption, mediatype: kind, quoted: quoted_for(jid)))
    keep_sent(result, data: data, mime: mime, name: name, kind: kind)
    render json: result
  rescue EvolutionApi::Error => e
    render_error(e.message, :service_unavailable)
  end

  # POST voice: a voice note recorded in the dock (params[:file]: whatever
  # the browser's MediaRecorder made, WebM / Ogg / MP4) to ?jid= or ?number=,
  # sent as WhatsApp's own voice message, not an audio file. Converted to Ogg
  # Opus first (WhatsappVoice), which also proves it is audio. The kind is
  # read from the file's bytes.
  def voice
    file = params[:file]
    return render_error('Record a voice message first.', :unprocessable_entity) unless file.respond_to?(:read)
    if file.size > WhatsappVoice::MAX_BYTES
      return render_error("Voice messages can be at most #{WhatsappVoice::MAX_SECONDS / 60} minutes.", :unprocessable_entity)
    end

    mime = Marcel::MimeType.for(file.tempfile, name: file.original_filename)
    return render_error('That recording is not audio WhatsApp can play.', :unprocessable_entity) unless WhatsappVoice.recording?(mime)

    jid = target_jid or return
    result = sent(jid, gateway.send_voice(number: jid, data: file.read, mimetype: mime))
    # What WhatsApp holds is the converted Ogg, so the save job fetches it.
    keep_sent(result, kind: 'audio')
    render json: result
  rescue EvolutionApi::Error => e
    render_error(e.message, e.is_a?(WhatsappVoice::ConversionError) ? :unprocessable_entity : :service_unavailable)
  end

  # GET file/:id: a message's photo, video, voice note or document, so the
  # dock can show a photo full size and open a PDF: the saved copy when
  # there is one (WhatsappMediaFile), else fetched from WhatsApp through the
  # gateway and saved in the background for next time. Photos and PDFs open
  # in the browser; anything else downloads, so a file can never run as a
  # page on this site. Cached in the browser for a day: a message's media
  # never changes.
  def file
    id = params[:id].to_s
    return head(:not_found) unless id.match?(/\A[A-Za-z0-9_-]{6,80}\z/)
    return if send_saved(id)

    media = gateway.media(id, stored: (WhatsappCache.store.read(album_item_key(id)) unless dock_number.cloud?))
    data = Base64.decode64(media['base64'].to_s)
    return render(plain: 'That file is no longer available on WhatsApp.', status: :not_found) if data.empty?

    mime = media['mimetype'].to_s.split(';').first.to_s.strip.downcase
    name = File.basename(media['fileName'].to_s).presence
    WhatsappMediaFile.keep_later(dock_number, id, data: data, mime: mime, name: name)
    inline = INLINE_TYPES.include?(mime)
    expires_in 1.day, private: true
    send_data data, type: inline ? mime : 'application/octet-stream', disposition: inline ? 'inline' : 'attachment',
                    filename: name || "whatsapp-#{id}"
  rescue EvolutionApi::Error => e
    # Opened in its own tab (a video, a PDF), so say it in words rather than
    # showing the gateway's error and WhatsApp's media URL.
    Rails.logger.info("[WhatsappChats] file #{id} on #{gateway.instance}: #{e.message.first(300)}")
    render plain: file_error_text(e.message), status: :bad_gateway
  end

  # The file of message id for #forward: { data:, mime:, name: }, or nil
  # after rendering why not. Kept to MAX_FILE, as an upload is: the whole
  # file passes through this request twice (in, then out as base64).
  def forward_media(id)
    saved = saved_media(id)
    return saved if saved

    media = gateway.media(id, stored: (WhatsappCache.store.read(album_item_key(id)) unless dock_number.cloud?))
    data = Base64.decode64(media['base64'].to_s)
    if data.empty?
      render_error('That file is no longer on WhatsApp, so it cannot be forwarded from here.', :unprocessable_entity)
      return
    end
    if data.bytesize > MAX_FILE
      render_error("Files over #{MAX_FILE / 1.megabyte} MB cannot be forwarded from here. Forward it from the phone.",
                   :unprocessable_entity)
      return
    end

    mime = media['mimetype'].to_s.split(';').first.to_s.strip.downcase.presence || 'application/octet-stream'
    name = File.basename(media['fileName'].to_s).presence
    WhatsappMediaFile.keep_later(dock_number, id, data: data, mime: mime, name: name)
    { data: data, mime: mime, name: name }
  rescue EvolutionApi::Error => e
    Rails.logger.info("[WhatsappChats] forward #{id} on #{gateway.instance}: #{e.message.first(300)}")
    render_error(file_error_text(e.message), :bad_gateway)
    nil
  end

  # Saved files at most this big are passed through the app; a bigger video
  # or voice note is fetched by the browser straight from the store, on a
  # short-lived signed link (R2 only). PDFs and photos always pass through:
  # the dock reads PDFs with fetch(), which another site's link would refuse.
  PASS_THROUGH = 8.megabytes

  # Sends message id's saved file (WhatsappMediaFile), if there is one.
  # Returns whether it did; false (and WhatsApp is asked instead) when the
  # store cannot give it.
  def send_saved(id)
    row = WhatsappMediaFile.found(gateway.instance, id) or return false
    mime = row.content_type.to_s
    inline = INLINE_TYPES.include?(mime)
    type = inline ? mime : 'application/octet-stream'
    name = File.basename(row.file_name.to_s).presence || "whatsapp-#{id}"
    if row.byte_size.to_i > PASS_THROUGH && %w[video audio].include?(row.kind) &&
       (url = WhatsappMediaStore.url(row.object_key, content_type: type, file_name: name, inline: inline))
      expires_in 5.minutes, private: true
      redirect_to url, allow_other_host: true
      return true
    end

    data = row.read or return false
    expires_in 1.day, private: true
    send_data data, type: type, disposition: inline ? 'inline' : 'attachment', filename: name
    true
  rescue WhatsappMediaStore::Error => e
    Rails.logger.warn("[WhatsappChats] saved file #{id} not read: #{e.message.first(300)}")
    false
  end

  # Message id's saved file for #forward_media, or nil.
  def saved_media(id)
    row = WhatsappMediaFile.found(gateway.instance, id) or return
    return if row.byte_size.to_i > MAX_FILE

    data = row.read or return
    { data: data, mime: row.content_type.presence || 'application/octet-stream', name: File.basename(row.file_name.to_s).presence }
  rescue WhatsappMediaStore::Error => e
    Rails.logger.warn("[WhatsappChats] saved file #{id} not read: #{e.message.first(300)}")
    nil
  end

  # Saves a file just sent (#sent's result) under its new message id, from
  # data when given, else fetched from WhatsApp by the job.
  def keep_sent(result, data: nil, mime: nil, name: nil, kind: nil)
    kind = 'image' if kind == 'sticker'
    WhatsappMediaFile.keep_later(dock_number, result[:id], data: data, mime: mime, name: name, kind: kind,
                                                           chat_jid: result[:sent_jid], message_at: Time.current)
  end

  # Sends media (#forward_media) to jid as its kind. text: the message as the
  # dock shows it ("📷 caption", "📄 name caption"), of which the caption is
  # sent again.
  def send_forwarded(jid, kind, media, text)
    case kind
    when 'audio'
      gateway.send_voice(number: jid, data: media[:data], mimetype: media[:mime])
    when 'sticker'
      raise EvolutionApi::Error, 'Stickers cannot be forwarded from this number.' unless gateway.respond_to?(:send_sticker)

      gateway.send_sticker(number: jid, data: media[:data])
    else
      name = media[:name] || { 'image' => 'photo.jpg', 'video' => 'video.mp4' }[kind] || 'document'
      gateway.send_media(number: jid, data: media[:data], mimetype: media[:mime], file_name: name,
                         caption: forward_caption(kind, text, name), mediatype: kind)
    end
  end

  # The caption inside the dock's line for a photo, video or document
  # (WhatsappInbox.text_of): "📷 Photo" has none, "📄 offer.pdf Call me" has
  # "Call me".
  def forward_caption(kind, text, name)
    case kind
    when 'image' then text.sub(/\A📷 ?/, '').sub(/\APhoto\z/, '')
    when 'video' then text.sub(/\A🎥 ?/, '').sub(/\AVideo\z/, '')
    else text.sub(/\A📄 ?/, '').delete_prefix(name).delete_prefix('Document').strip
    end.strip.presence
  end

  # WhatsApp keeps a file on its media servers for a few weeks; after that the
  # gateway has to ask the phone to send it again, which fails when the phone
  # is offline, has deleted it, or its link has stopped working.
  def file_error_text(message)
    if message.match?(/fetch stream|mmg\.whatsapp\.net|media.*(not found|expired)/i)
      'This file is no longer on WhatsApp’s servers, and the phone did not send it again. ' \
        'Open it on the phone itself. If recent files fail too, re-link this number under Settings → WhatsApp.'
    else
      'WhatsApp could not send this file just now. Try again in a minute.'
    end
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

  # POST archive?jid=[&alt[]=]: archived=true moves the chat under the list's
  # "Archived", archived=false brings it back (WhatsappArchive). It is also
  # archived on the phone, where the number is an Evolution one; that failing
  # (an old chat with no last message Evolution can find) does not undo it
  # here. JSON { archived:, phone: } -- phone: whether the phone was told. The
  # whole inbox only.
  def archive
    return render_error('Only the whole inbox can archive chats.', :forbidden) unless inbox_user?

    archived = ActiveModel::Type::Boolean.new.cast(params[:archived]) != false
    WhatsappArchive.set!(gateway.instance, @jids, archived: archived)
    # As on WhatsApp, an archived chat is no longer pinned.
    WhatsappPins.set!(gateway.instance, current_user.id, @jids, pinned: false) if archived
    phone = begin
      # The phone's own address: WhatsApp files a LID chat under the phone too.
      gateway.archive_chat(@jids.find { |j| WhatsappInbox.phone_of(j) } || @jid, archive: archived)
      !dock_number.cloud?
    rescue EvolutionApi::Error => e
      Rails.logger.warn("[WhatsappChats] archive not sent to the phone: #{e.message}")
      false
    end
    render json: { archived: archived, phone: phone }
  end

  # POST pin?jid=[&alt[]=]: pinned=true keeps the chat at the top of this
  # user's list, pinned=false takes it off (WhatsappPins: the dock's own, as
  # Evolution cannot pin on the phone). JSON { pinned: unix time or null }.
  # At most WhatsappPins::MAX, as on WhatsApp. The whole inbox only.
  def pin
    return render_error('Only the whole inbox can pin chats.', :forbidden) unless inbox_user?

    pinned = ActiveModel::Type::Boolean.new.cast(params[:pinned]) != false
    render json: { pinned: WhatsappPins.set!(gateway.instance, current_user.id, @jids, pinned: pinned) }
  rescue WhatsappPins::Full
    render_error("You can pin up to #{WhatsappPins::MAX} chats. Unpin one first.", :unprocessable_entity)
  end

  # GET groups: JSON { groups: [...] }, every group the number is in, for the
  # list's "Groups" filter (WhatsappInbox.groups); the chat list itself holds
  # only the latest chats. ?wa_number=all: each linked number's groups, tagged
  # with their number as in #merged_index. The whole inbox only.
  def groups
    return render_error('Only the whole inbox lists groups.', :forbidden) unless inbox_user?
    return render json: { groups: all_numbers_groups } if all_numbers?
    return render json: { groups: [] } unless gateway_available?

    render json: { groups: number_groups }
  rescue EvolutionApi::Error => e
    render_error(e.message, :service_unavailable)
  end

  # GET labelled?name=: JSON { chats: [...], more: }, every chat of the
  # number that carries the label called name -- not only the latest ones
  # the list holds -- for the label chips (#number_labelled). A group with no
  # messages yet is not among them; the dock adds those from #groups.
  # Answers within LABEL_BUDGET with the chats found so far; more: true says
  # some chats' labels are still unread, and the dock asks again (the labels
  # read meanwhile are kept, so each answer picks up where the last stopped).
  # ?wa_number=all: each linked number's, tagged as in #merged_index.
  # The whole inbox only.
  LABEL_BUDGET = 4 # seconds

  def labelled
    return render_error('Only the whole inbox filters by label.', :forbidden) unless inbox_user?

    name = params[:name].to_s.strip
    return render json: { chats: [], more: false } if name.blank?

    @label_deadline = WhatsappLabels.now + LABEL_BUDGET
    @labels_left = 0
    @labels_total = 0
    return render json: { chats: all_numbers_labelled(name), **label_progress } if all_numbers?
    return render json: { chats: [], more: false } unless gateway_available?

    render json: { chats: number_labelled(name), **label_progress }
  rescue EvolutionApi::Error => e
    render_error(e.message, :service_unavailable)
  end

  # POST label?jid=[&alt[]=]: label_id put on the chat (add=true) or taken
  # off (add=false), here and on the phone (WhatsappLabels.set!). Labels are
  # the WhatsApp Business app's own; they are made on the phone. JSON
  # { labels: [ids] }. The whole inbox only.
  def label
    return render_error('Only the whole inbox can label chats.', :forbidden) unless inbox_user?

    label_id = params[:label_id].to_s
    unless label_catalog.any? { |l| l[:id] == label_id }
      return render_error('That label is not on this WhatsApp number. Make labels in the WhatsApp Business app.', :unprocessable_entity)
    end

    add = ActiveModel::Type::Boolean.new.cast(params[:add]) != false
    # The chat's phone, so Evolution files it where WhatsApp does; a group by its own address.
    number = @jids.filter_map { |j| WhatsappInbox.phone_of(j) }.first || @jid
    ids = WhatsappLabels.set!(gateway, @jids, label_id, add: add, number: number)
    render json: { labels: ids }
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

  # POST contact { phone:, name:, to_phone: }: "Save contact" in the dock.
  # Saves the number under that name for the company (WhatsappContact), which
  # the dock then shows for it everywhere; with to_phone, also in the address
  # book of the phone the chat's number is linked on (WhatsappPhoneContacts).
  # The CRM's copy stands when the phone's fails: JSON { name:, phone:,
  # phone_saved:, phone_error:, message: }. The whole inbox only.
  def save_contact
    return render_error('Only the whole inbox can save contacts.', :forbidden) unless inbox_user?

    phone = params[:phone].to_s.gsub(/\D/, '')
    return render_error('This chat has no phone number to save.', :unprocessable_entity) unless phone.match?(WhatsappContact::PHONE)

    contact = WhatsappContact.save_for!(whatsapp_delivery_company, phone, params[:name], user: current_user)
    WhatsappLeadMaker.crm_changed!(whatsapp_delivery_company)
    phone_error = nil
    to_phone = ActiveModel::Type::Boolean.new.cast(params[:to_phone]) ? true : false
    if to_phone
      begin
        WhatsappPhoneContacts.save!(dock_number, phone: phone, name: contact.name)
        contact.saved_on!(dock_number.instance)
      rescue WhatsappPhoneContacts::Error => e
        contact.phone_failed!(e.message)
        phone_error = e.message
      end
    end
    phone_saved = to_phone && phone_error.nil?
    render json: { name: contact.name, phone: phone, phone_saved: phone_saved, phone_error: phone_error,
                   message: phone_saved ? "Saved “#{contact.name}” in the CRM and on the phone." : "Saved “#{contact.name}” in the CRM." }
  rescue ActiveRecord::RecordInvalid => e
    render_error(e.record.errors.full_messages.to_sentence, :unprocessable_entity)
  end

  # GET templates: the composer's saved replies (WhatsappTemplate), JSON
  #   { templates: [{ id:, title:, body:, media: { name:, type:, size:, image:, url: } }],
  #     me:, company:, manage_url: }
  # media only on a template with a photo or PDF; url fetches it
  # (WhatsappTemplatesController#media), versioned so an edit is never cached.
  # me / company fill {my_name} / {company}; manage_url (admins only) is where
  # they are edited. Anyone who has the dock, lead-only users too: the text is
  # the company's own, and nothing is sent from here.
  def templates
    admin = current_user.super_admin? || current_user.admin? || current_user.developer?
    render json: {
      templates: WhatsappTemplate.for_company(whatsapp_delivery_company).listed.map do |t|
        t.as_choice(media_url: (media_whatsapp_template_path(t, v: t.updated_at.to_i) if t.media?))
      end,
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
  #
  # On a QR-linked number with calls on (WhatsappNumber#voice?, WaVoice) the
  # same actions answer with { voice: { ws:, ticket: } } instead of an SDP:
  # the browser opens the call's audio on the wa_voice service with it.
  MAX_SDP = 20_000

  # GET calls/ringing: incoming calls ringing now, for a dock opened mid-ring.
  def ringing_calls
    return render json: { calls: [] } unless dock_number.calls?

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

    return render json: { call: call.as_event, sdp: call.offer_sdp } if dock_number.cloud?

    render json: { call: call.as_event,
                   voice: WaVoice.session(request, op: 'answer', number: dock_number, user: current_user, call: call.call_id) }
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

  # GET calls/:call_id/recording: plays a recorded call ("Record calls" on
  # Settings → WhatsApp), fetched from wa_voice as it is played. For admins,
  # whoever sees the whole inbox, the number's own users and the agent on the call.
  # Any of the company's calls, not only the dock's number's: the call log
  # and Settings link here without ?wa_number=.
  def call_recording
    call = company_call or return
    return head(:forbidden) unless can_hear_recording?(call)
    return head(:not_found) unless call.recording? && call.whatsapp_number

    status, body, content_range = WaVoice.recording(call.whatsapp_number, call.call_id, range: request.headers['Range'])
    response.headers['Accept-Ranges'] = 'bytes'
    response.headers['Content-Range'] = content_range if content_range
    response.headers['Cache-Control'] = 'private, no-store'
    send_data body, type: call.recording_type, disposition: 'inline', status: status,
                    filename: "whatsapp-call-#{call.created_at.strftime('%Y%m%d-%H%M')}.#{call.recording_format}"
  rescue WaVoice::Error => e
    render plain: e.message, status: :service_unavailable
  end

  # DELETE calls/:call_id/recording: removes it for good (admins only).
  def delete_call_recording
    call = company_call or return
    return render_error('Only an administrator can delete call recordings.', :forbidden) unless WhatsappCall.recordings_admin?(current_user)

    WaVoice.delete_recording(call.whatsapp_number, call.call_id) if call.recording? && call.whatsapp_number
    call.update!(recording_format: nil, recording_size: nil) if call.has_attribute?(:recording_format)
    render json: { ok: true }
  rescue WaVoice::Error => e
    render_error(e.message, :service_unavailable)
  end

  # POST calls: calls ?jid= / ?number= with the browser's SDP offer
  # (params[:sdp]); { call: }. Meta answers the offer on the calls webhook,
  # broadcast to the dock as answer_sdp.
  def start_call
    return start_voice_call if dock_number.voice?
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

  # POST calls on a QR-linked number: { voice: { ws:, ticket: } }; the call is
  # placed when the browser opens the audio with it, and its record made from
  # wa_voice's "outgoing" event (WaVoiceEvents).
  def start_voice_call
    jid = target_jid or return
    phone = jid_phone(jid)
    return render_error('This chat has no phone number to call.', :unprocessable_entity) if phone.blank?

    render json: { voice: WaVoice.session(request, op: 'dial', number: dock_number, user: current_user, to: phone,
                                                   name: params[:name].to_s.squish.presence) }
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

  # A call of this company by its id, whichever number it was on.
  def company_call
    call = WhatsappCall.find_by(call_id: params[:call_id].to_s, company: whatsapp_delivery_company)
    return call if call

    render_error('That call was not found.', :not_found)
    nil
  end

  def can_hear_recording?(call)
    WhatsappCall.recordings_admin?(current_user) || all_inboxes? || own_inbox_number&.id == call.whatsapp_number_id ||
      [call.answered_by_user_id, call.started_by_user_id].include?(current_user.id)
  end

  # The whole inbox takes any call on its number (find_call keeps to the
  # dock's number); anyone else only their own leads'.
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
    if dock_number.cloud?
      gateway.call_action(call.call_id, action)
    else
      WaVoice.end_call(dock_number, call.call_id, action)
    end
  rescue EvolutionApi::Error, WaVoice::Error => e
    Rails.logger.info("[WhatsappCall] #{call.call_id} #{action}: #{e.message}")
  end

  def cloud_template_list
    WhatsappCache.store.fetch("whatsapp-cloud-templates/#{dock_number.instance}", expires_in: 10.minutes) { gateway.templates }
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
  MESSAGE_ID = /\A[0-9A-Za-z_.:-]{6,128}\z/

  # A message's key from the dock's { id:, from_me:, participant: } (the
  # participant: a group message's sender); nil for an id that is not one.
  def message_key(given)
    return unless given.respond_to?(:[]) && given[:id].to_s.match?(MESSAGE_ID)

    key = { id: given[:id].to_s, fromMe: ActiveModel::Type::Boolean.new.cast(given[:from_me]) == true }
    participant = given[:participant].to_s
    key[:participant] = participant if participant.match?(WhatsappInbox::JID) && !key[:fromMe]
    key
  end

  # The app's own copy of message id (WhatsappMessage, saved whenever the
  # thread is read; group messages are not kept), for #edit and #unsend:
  # { from_me:, sent_at:, remote_jid:, phone:, kind: }, or nil.
  def own_message(id)
    row = WhatsappMessage.where(instance: dock_number.instance, message_id: id)
                         .pick(:from_me, :sent_at, :remote_jid, :phone, :kind)
    %i[from_me sent_at remote_jid phone kind].zip(row).to_h if row
  end

  # When it was sent, for the time limits: the copy's time, else params[:ts]
  # from the dock, else nil (WhatsApp then decides).
  def message_time(row)
    return row[:sent_at] if row

    ts = params[:ts].to_i
    Time.zone.at(ts) if ts.positive?
  end

  # The address the message itself is filed under. One person's thread is
  # read from their LID and their phone (WhatsappInbox.chats), and Evolution
  # refuses an edit named by the other one ("RemoteJid does not match"). The
  # copy's address counts only when it is the same person as jid, which
  # #target_jid has checked the user may write to.
  def message_jid(jid, row)
    other = row && row[:remote_jid].to_s
    return jid if other.blank? || other == jid || !other.match?(WhatsappInbox::JID)

    phone = jid_phone(jid)
    phone.present? && row[:phone] == phone ? other : jid
  end

  # An edit or delete made from the dock, laid over the thread each time it
  # is read (#with_own_changes): { text:, ts: } for an edit, { deleted: true }.
  CHANGE_TTL = 30.days

  def change_key(id)
    "whatsapp-changed/#{dock_number.instance}/#{id}"
  end

  def remember_change(id, **change)
    WhatsappCache.store.write(change_key(id), (WhatsappCache.store.read(change_key(id)) || {}).merge(change), expires_in: CHANGE_TTL)
  end

  # The thread with the dock's own edits and deletes on it: an edit keeps
  # its new text and its place (Evolution stamps an edited message with the
  # time of the edit, which moved it to the bottom), and a deleted message is
  # marked even if the gateway's copy is not.
  CAPTION_MARKS = { 'image' => '📷', 'video' => '🎥' }.freeze

  def with_own_changes(list)
    ids = list.filter_map { |m| m[:id].to_s.presence if m[:from_me] }
    return list if ids.empty?

    changes = WhatsappCache.store.read_multi(*ids.map { |id| change_key(id) })
    return list if changes.empty?

    list.each do |m|
      change = changes[change_key(m[:id])]
      next unless change

      m[:deleted] = true if change[:deleted]
      next unless change[:text]

      # A caption reads as WhatsappInbox.text_of writes it ("📷 caption").
      text = [CAPTION_MARKS[m[:kind].to_s], change[:text]].compact.join(' ')
      # The thread was just saved from the gateway's copy, which may still
      # hold the old text (#keep_messages): the app's copy keeps the new one.
      if m[:text] != text
        [WhatsappMessage, (WhatsappGroupMessage if WhatsappGroupMessage.table_exists?)].compact.each do |copy|
          copy.where(instance: dock_number.instance, message_id: m[:id]).update_all(body: text)
        end
      end
      m[:text] = text
      m[:edited] = true
      if change[:ts].to_i.positive?
        m[:ts] = change[:ts].to_i
        m[:at] = Time.zone.at(m[:ts]).iso8601
      end
    end.sort_by { |m| m[:ts].to_i }
  end

  # The dock number's chats matching term (#search), newest first: found by
  # what Evolution keeps of each chat, then made into list entries (and so
  # named, CRM names included) for the hits only. The number's groups that
  # match, when the Groups list has read them lately, are added after.
  # { chats:, contacts: }.
  def number_search(term)
    raw = WhatsappChatList.every(gateway, wait: false)
    known = contacts
    names = WhatsappInbox.contact_names(known)
    lids = WhatsappInbox.contact_lid_phones(known)
    saved = saved_names
    # A number typed in any form: "0300-1234567", "+92 300 1234567".
    digits = term.delete('^0-9').sub(/\A0+/, '') if term.match?(/\A[\d\s+()-]+\z/)
    digits = nil if digits.to_s.length < 3
    crm = crm_tails_named(term) unless digits
    # A renamed group by its name now, not only the one Evolution kept.
    subjects = digits ? {} : WhatsappGroupNames.cached(gateway.instance, WhatsappInbox.group_jids(raw))

    hits = raw.select do |chat|
      jid = chat['remoteJid'].to_s
      next false if jid.match?(WhatsappInbox::HIDDEN_JID)

      phone = WhatsappInbox.phone_for(chat, lids)
      next phone.to_s.include?(digits) if digits
      next true if phone && crm.include?(phone.last(10))

      last = chat['lastMessage'].is_a?(Hash) ? chat['lastMessage'] : {}
      own = [subjects[jid], chat['pushName'], names[jid], (names["#{phone}@s.whatsapp.net"] if phone),
             saved[jid], (saved["#{phone}@s.whatsapp.net"] if phone)]
      own << last['pushName'] unless jid.end_with?('@g.us') || last.dig('key', 'fromMe') == true
      own.any? { |n| WhatsappInbox.real_name?(n, jid) && named_like?(n, term) }
    end.first(MAX_FOUND)

    found = hits.any? ? with_labels(mark_archived(apply_read_marks(dock_chats(hits)))) : []
    chatted = raw.filter_map { |chat| WhatsappInbox.phone_for(chat, lids)&.last(10) }.to_set
    { chats: found + matching_groups(term, found, digits), contacts: contacts_found(term, digits, chatted) }
  end

  # The number's groups named like term that are not among found, from the
  # Groups list's copy (#number_groups) when there is one: a group nobody
  # has written in lately is not in findChats at all.
  def matching_groups(term, found, digits)
    return [] if digits || dock_number.cloud?

    raw = WhatsappCache.store.read("whatsapp-groups/#{gateway.instance}")
    return [] if raw.blank?

    seen = found.map { |c| c[:jid] }
    groups = WhatsappInbox.groups(raw).select { |g| !seen.include?(g[:jid]) && named_like?(g[:name], term) }
    groups.empty? ? [] : with_labels(mark_archived(groups.first(MAX_FOUND)))
  end

  # Every linked number's chats matching term for "All numbers"; a number
  # whose gateway fails is left out, as in #merged_index. A contact is listed
  # only when none of the numbers found a chat with them.
  def all_numbers_search(term)
    ready_to_search(linked_numbers)
    found = linked_numbers.filter_map do |n|
      with_dock_number(n) do
        tag = { number_id: n.id, number_label: n.label, instance: n.instance, cloud: n.cloud? }
        number_search(term).then { |f| f.merge(chats: f[:chats].map { |chat| chat.merge(tag) }) }
      end
    rescue EvolutionApi::Error => e
      Rails.logger.warn("[WhatsappChats] #{n.label}: chats not searched: #{e.message}")
      nil
    end
    chats = found.flat_map { |f| f[:chats] }
    chatted = chats.filter_map { |c| c[:phone]&.last(10) }
    contacts = found.flat_map { |f| f[:contacts] }.uniq { |c| c[:phone].last(10) }
                    .reject { |c| chatted.include?(c[:phone].last(10)) }.first(FOUND_CONTACTS)
    { chats: chats, contacts: contacts }
  end

  # The last 10 digits of the mobiles of the leads, customers and suppliers
  # named like term, for #number_search: a chat with a CRM number is listed
  # by that name (WhatsappInbox.crm_names).
  CRM_SEARCH_MAX = 200

  def crm_tails_named(term)
    WhatsappInbox::CRM_TYPES.flat_map do |type|
      ids = WhatsappContact.with_words(type.constantize, :name, term).limit(CRM_SEARCH_MAX).pluck(:id)
      next [] if ids.empty?

      Contact.where(contactable_type: type, contactable_id: ids).pluck(Arel.sql(WhatsappInbox::CRM_MOBILE_SQL))
    end.compact.to_set | WhatsappContact.tails_named(whatsapp_delivery_company, term)
  rescue ActiveRecord::ActiveRecordError => e
    Rails.logger.warn("[WhatsappChats] CRM names not searched: #{e.message}")
    Set.new
  end

  # The members a group message @mentions (params[:mentions], their jids
  # from #participants), for EvolutionApi#send_text: only those whose
  # "@<digits>" is still in the text, so WhatsApp shows each as a name. None
  # outside groups.
  MAX_MENTIONS = 50

  def mentions_for(jid, text)
    return unless jid.end_with?('@g.us')

    Array(params[:mentions]).map(&:to_s).uniq.first(MAX_MENTIONS).select do |m|
      m.match?(WhatsappInbox::JID) && !m.end_with?('@g.us') && text.include?("@#{m.split('@').first}")
    end.presence
  end

  # #participants' members, named and sorted. A member's LID and phone, when
  # WhatsApp gives both, are kept for the thread's mention naming (#lid_phones).
  def participant_list(raw)
    mine = own_jids.map { |j| j.to_s.sub(/:\d+@/, '@') }
    members = raw.filter_map do |p|
      jid = p['id'].to_s
      next unless jid.match?(WhatsappInbox::JID)

      phone = WhatsappInbox.phone_of(jid) || WhatsappInbox.phone_of(p['phoneNumber'].to_s)
      next if mine.include?(jid) || (phone && mine.include?("#{phone}@s.whatsapp.net"))

      WhatsappCache.store.write(lid_cache_key(jid), phone, expires_in: 30.days) if phone && jid.end_with?('@lid')
      { jid: jid, phone: phone, admin: p['admin'].present?, push: p['name'].to_s.strip.presence }
    end
    phones = members.to_h { |m| [m[:jid], m[:phone]] }.compact
    labels = WhatsappMentions.labels(members.map { |m| m[:jid] }, lid_phones: phones,
                                                                  names: WhatsappInbox.contact_names(contacts),
                                                                  crm_names: crm_names_for(phones.values),
                                                                  saved: saved_names)
    members.map do |m|
      name = labels[m[:jid]] || ("~#{m[:push]}" if m[:push])
      { jid: m[:jid], phone: m[:phone], name: name, admin: m[:admin] }
    end.sort_by { |m| [m[:admin] ? 0 : 1, m[:name] ? 0 : 1, m[:name].to_s.delete('~+').downcase] }
  end

  # The jids #common_groups looks for: the chat's own, its phone's, and the
  # LIDs known to be that phone's (WhatsappInbox.contact_lid_phones).
  def common_group_addresses
    jids = [params[:jid], *Array(params[:alt]).first(3)].map(&:to_s).select { |j| j.match?(WhatsappInbox::JID) && !j.end_with?('@g.us') }
    phone = WhatsappShare.normalize_phone(params[:number]).presence || jids.filter_map { |j| WhatsappInbox.phone_of(j) }.first
    return jids unless phone

    lids = WhatsappInbox.contact_lid_phones(contacts).filter_map { |lid, number| lid if number == phone }
    jids | ["#{phone}@s.whatsapp.net"] | lids
  end

  # The user's lead with this phone (international digits), for the contact
  # panel: { id:, name:, url: }, or nil. The leads page's scope, as
  # #lead_number; the newest when the number is on more than one.
  def lead_for(phone)
    contact = Contact.where(contactable_type: 'Lead', contactable_id: get_leads_scope_for_role.select(:id))
                     .where("#{WhatsappInbox::CRM_DIGITS_SQL} LIKE ?", "%#{phone.last(10)}%")
                     .order(contactable_id: :desc).first
    lead = contact && Lead.find_by(id: contact.contactable_id)
    { id: lead.id, name: lead.name, url: flattened_lead_path(lead) } if lead
  rescue StandardError => e
    Rails.logger.warn("[WhatsappChats] lead not looked up: #{e.class}: #{e.message}")
    nil
  end

  # The message a reply quotes (params[:quote] { id:, from_me:, participant:,
  # text: }), as EvolutionApi#send_text and #send_media take it; nil when not a reply.
  QUOTED_TEXT = 1000

  def quoted_for(jid)
    quote = params[:quote]
    key = message_key(quote) or return
    key.delete(:participant) unless jid.end_with?('@g.us')
    { key: key.merge(remoteJid: jid), message: { conversation: quote[:text].to_s.truncate(QUOTED_TEXT).presence || '…' } }
  end

  def sent(jid, message)
    sent_jid = message.dig('key', 'remoteJid').to_s
    sent_jid = nil unless sent_jid.match?(WhatsappInbox::JID)
    phone = WhatsappInbox.phone_of(sent_jid)
    WhatsappCache.store.write(lid_cache_key(jid), phone, expires_in: 30.days) if jid.end_with?('@lid') && phone
    keep_messages(message, phone: phone || jid_phone(jid), sent_by: current_user.id)
    { jid: jid, sent_jid: sent_jid, id: message.dig('key', 'id'), sent_by: user_label(current_user) }
  end

  # The thread's outgoing messages that someone sent from the app, named
  # (sent_by:), from the app's own copy (WhatsappMessage#sent_by_user_id),
  # which #messages has just saved them into. Messages typed on the phone
  # itself have no sender. Never fails the thread.
  def with_senders(list)
    ids = list.filter_map { |m| m[:id].to_s.presence if m[:from_me] }
    return list if ids.empty?

    senders = WhatsappMessage.where(instance: dock_number.instance, message_id: ids)
                             .where.not(sent_by_user_id: nil).pluck(:message_id, :sent_by_user_id).to_h
    return list if senders.empty?

    names = User.where(id: senders.values.uniq).to_h { |u| [u.id, user_label(u)] }
    list.each { |m| m[:sent_by] = names[senders[m[:id].to_s]] if senders[m[:id].to_s] }
  rescue StandardError => e
    Rails.logger.warn("[WhatsappChats] senders not added: #{e.class}: #{e.message}")
    list
  end

  def user_label(user)
    user.name.presence || user.email.to_s.split('@').first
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

    { url: cable_path, ticket: WhatsappLive.ticket(gateway.instance, phone: number) }
  end

  # One ticket for several numbers' streams (#merged_index), or nil when none
  # of them has live updates. One whose webhook could not be checked just now
  # is in it all the same: it is most likely still set, and a dock keeps its
  # ticket for as long as the page is open.
  def merged_live(numbers)
    return unless numbers.map { |n| WhatsappLive.ensure_webhook(n.gateway) }.any?

    { url: cable_path, ticket: WhatsappLive.ticket_for_instances(numbers.map(&:instance)) }
  end

  def cable_path
    ActionCable.server.config.mount_path || '/cable'
  end

  # "All numbers" in the switcher (?wa_number=all), for a super admin of a
  # company with more than one number.
  def all_numbers?
    all_inboxes? && params[:wa_number].to_s == 'all' && whatsapp_numbers.size > 1
  end

  # GET index?wa_number=all: the chats of every linked number in one list,
  # newest first. Each chat names its number (number_id:, number_label:,
  # instance:, cloud:); the dock then reads and sends that chat with
  # ?wa_number=<its number_id>, so a reply goes out from the number the
  # customer wrote to. A customer who wrote to two numbers is two chats.
  # live: one ticket for all of their streams. A number whose gateway fails is
  # left out and named in errors:; only when all of them fail is it an error.
  def merged_index
    unless EvolutionApi.configured? || whatsapp_numbers.any?(&:cloud?)
      return render json: { state: 'not_configured', all: true, **number_choice }
    end

    numbers = linked_numbers
    return render json: { state: 'close', all: true, **number_choice } if numbers.empty?

    chats = []
    labels = []
    errors = []
    more = false
    older = list_page > 1
    raws = merged_raw_chats(numbers, list_page)
    numbers.each do |n|
      with_dock_number(n) do
        raw = raws.key?(n.id) ? raws[n.id] : WhatsappChatList.page(gateway, list_page, max_age: list_age)
        raise raw if raw.is_a?(Exception)

        more ||= WhatsappChatList.more?(raw, list_page)
        WhatsappChatList.warm(gateway) unless older
        raw = with_pinned_raw(raw) unless older
        tag = { number_id: n.id, number_label: n.label, instance: n.instance, cloud: n.cloud? }
        with_labels(mark_archived(apply_read_marks(dock_chats(raw)))).each { |chat| chats << chat.merge(tag) }
        label_catalog.each { |l| labels << l.merge(number_id: n.id) } unless older
      end
    rescue EvolutionApi::Error => e
      errors << "#{n.label}: #{e.message}"
    end
    return render_error(errors.join(' '), :service_unavailable) if errors.size == numbers.size

    chats = chats.sort_by { |c| c[:at].to_s }.reverse
    # An older page: each number's next chats (WhatsappChatList.page).
    return render json: { state: 'open', all: true, page: list_page, more: more, chats: chats, errors: errors } if older

    render json: { state: 'open', all: true, live: merged_live(numbers), labels: labels, page: 1, more: more,
                   chats: chats, errors: errors, **number_choice }
  end

  # ?page= of the list, 1 (the newest) unless asked.
  def list_page
    @list_page ||= params[:page].to_i.clamp(1, MAX_LIST_PAGE)
  end

  # How old a list kept for lack of news may be (WhatsappChatList.fetch).
  def list_age
    params[:check].present? ? WhatsappChatList::CHECK_AGE : WhatsappChatList::TTL
  end

  # #index's older page for one number (its pinned chats are on page 1).
  def older_chats
    raw = WhatsappChatList.page(gateway, list_page)
    chats = with_labels(mark_archived(apply_read_marks(dock_chats(raw))))
    { state: 'open', page: list_page, more: WhatsappChatList.more?(raw, list_page), chats: chats }
  end

  # { number id => its findChats (WhatsappChatList), or the error it ended in },
  # every Evolution number asked at once: each costs seconds on a number with
  # a long history, and in turn they added up. Their contacts are warmed in
  # the same threads (#contacts, cached). An official number is left out:
  # its list is the app's own database, read in the request's thread
  # (dock_chats), which a new thread would read without the tenant connection.
  def merged_raw_chats(numbers, page = 1)
    gateways = numbers.reject(&:cloud?).to_h { |n| [n.id, n.gateway] }
    return {} if gateways.size < 2

    age = list_age
    threads = gateways.map do |id, g|
      Thread.new do
        Thread.current.report_on_exception = false
        begin
          raw = WhatsappChatList.page(g, page, max_age: age)
          begin
            self.class.cached_contacts(g)
          rescue EvolutionApi::Error
            nil # names only: #contacts asks again in turn
          end
          [id, raw]
        rescue EvolutionApi::Error => e
          [id, e]
        end
      end
    end
    ActiveSupport::Dependencies.interlock.permit_concurrent_loads { threads.map(&:value) }.to_h
  end

  # The dock number's own address, for WhatsappInbox.edits to read edits of
  # the company's own messages. Its phone only: Evolution does not give out
  # the number's LID, so an own edit in a LID chat stays unread ("Edited").
  def own_jids
    return [] if dock_number.cloud?

    info = begin
      EvolutionApi.cached_instances[gateway.instance]
    rescue EvolutionApi::Error
      nil
    end
    phone = info&.dig(:phone).presence || dock_number.phone.presence
    phone ? ["#{WhatsappShare.normalize_phone(phone)}@s.whatsapp.net"] : []
  end

  # The dock number's WhatsApp Business labels (WhatsappLabels.catalog);
  # none for an official number, or when the gateway will not say.
  def label_catalog
    return [] if dock_number.cloud?

    @label_catalogs ||= {}
    @label_catalogs[dock_number.id] ||= WhatsappLabels.catalog(gateway)
  rescue EvolutionApi::Error => e
    Rails.logger.warn("[WhatsappChats] labels not read: #{e.message}")
    []
  end

  # labels: [ids] on each chat, from every address it has. The list still
  # loads without them when the gateway fails.
  def with_labels(chats)
    return chats if dock_number.cloud? || label_catalog.empty?

    found = WhatsappLabels.for_jids(gateway, chats.flat_map { |c| c[:jids] })
    chats.each { |chat| chat[:labels] = chat[:jids].flat_map { |j| found[j] || [] }.uniq }
  rescue EvolutionApi::Error => e
    Rails.logger.warn("[WhatsappChats] chat labels not read: #{e.message}")
    chats
  end

  # The ids of rows (WhatsappMessage, the lead card's) that are our messages
  # from a catch-up batch, as #mark_late. numbers: { id => WhatsappNumber }.
  def late_rows(rows, numbers)
    rows.select(&:from_me).group_by(&:whatsapp_number_id).flat_map do |id, mine|
      number = numbers[id]
      next [] unless number && !number.cloud?

      late = WhatsappLateBatches.among(number, mine.map { |r| r.sent_at.to_i }).to_set
      mine.filter_map { |r| r.id if late.include?(r.sent_at.to_i - (r.sent_at.to_i % 60)) }
    end.to_set
  end

  # late: true on our messages that came in a catch-up batch (WhatsappLateBatches):
  # sent earlier, their time is only when the gateway got them. The dock
  # moves a late reply after the message it quotes, and marks the rest.
  def mark_late(list)
    return list if dock_number.cloud?

    mine = list.select { |m| m[:from_me] && m[:ts].to_i.positive? }
    return list if mine.empty?

    late = WhatsappLateBatches.among(dock_number, mine.map { |m| m[:ts] }).to_set
    mine.each { |m| m[:late] = true if late.include?(m[:ts].to_i - (m[:ts].to_i % 60)) }
    list
  end

  # archived: true on the chats archived in the dock (WhatsappArchive), and
  # pinned: when this user pinned the chat (WhatsappPins), else nil.
  def mark_archived(chats)
    marks = WhatsappArchive.for(gateway.instance)
    pins = WhatsappPins.for(gateway.instance, current_user.id)
    chats.each do |chat|
      chat[:archived] = WhatsappArchive.archived?(marks, chat[:jids])
      chat[:pinned] = WhatsappPins.pinned_at(pins, chat[:jids])
    end
  end

  # raw (findChats, the latest chats; read when nil) with the user's pinned
  # chats it does not hold: a pinned chat stays at the top however long ago
  # it last moved. Each is asked for alone (findChats' where), kept
  # PINNED_TTL: one that moves again is in the latest list anyway. A pinned
  # chat the gateway fails on is left out this time.
  PINNED_TTL = 10.minutes

  def with_pinned_raw(raw = nil)
    raw ||= WhatsappChatList.fetch(gateway)
    return raw unless gateway.is_a?(EvolutionApi)

    pins = WhatsappPins.for(gateway.instance, current_user.id)
    return raw if pins.empty?

    listed = raw.to_set { |chat| chat['remoteJid'].to_s }
    extra = pins.filter_map do |pin|
      jids = Array(pin['jids'])
      next if jids.any? { |jid| listed.include?(jid) }

      jids.lazy.filter_map { |jid| pinned_chat(jid) }.first
    end
    extra.empty? ? raw : raw + extra
  end

  def pinned_chat(jid)
    WhatsappCache.store.fetch("whatsapp-pinned-chat/#{gateway.instance}/#{jid}", expires_in: PINNED_TTL) do
      gateway.chats(limit: 1, jid: jid).first || false
    end.presence
  rescue EvolutionApi::Error => e
    Rails.logger.warn("[WhatsappChats] pinned chat #{jid} not read: #{e.message}")
    nil
  end

  # The dock number's groups (#groups), cached: WhatsApp answers slowly, one
  # profile-photo lookup per group.
  GROUPS_TTL = 15.minutes

  def number_groups
    return [] if dock_number.cloud?

    raw = WhatsappCache.store.fetch("whatsapp-groups/#{gateway.instance}", expires_in: GROUPS_TTL) do
      gateway.groups.tap { |list| WhatsappGroupNames.remember(gateway.instance, list) }
    end
    with_labels(mark_archived(WhatsappInbox.groups(raw)))
  end

  # The dock number's chats carrying the label called name (#labelled), from
  # every chat it has (WhatsappChatList.every), newest first. Evolution
  # cannot search by label, so each chat's labels are read once and kept
  # (WhatsappLabels.for_jids, then kept in step by the labels webhook).
  MAX_LABELLED = 300

  def number_labelled(name)
    return [] if dock_number.cloud?

    ids = label_catalog.filter_map { |l| l[:id] if l[:name] == name }
    return [] if ids.empty?

    raw = WhatsappChatList.every(gateway)
    found, left = WhatsappLabels.for_jids_until(gateway, raw.map { |chat| chat['remoteJid'] }, deadline: @label_deadline)
    @labels_left = @labels_left.to_i + left
    @labels_total = @labels_total.to_i + raw.size
    hits = raw.select { |chat| (Array(found[chat['remoteJid'].to_s]) & ids).any? }.first(MAX_LABELLED)
    return [] if hits.empty?

    with_labels(mark_archived(apply_read_marks(dock_chats(hits))))
  end

  # more: whether some chats' labels are still unread; checked / total: how
  # many chats have been looked through so far, for the dock's progress.
  def label_progress
    { more: @labels_left.positive?, checked: @labels_total - @labels_left, total: @labels_total }
  end

  # Every linked number's chats with the label for "All numbers" (each
  # number has its own copy of a label, matched by name); a number whose
  # gateway fails is left out, as in #merged_index.
  def all_numbers_labelled(name)
    linked_numbers.reject(&:cloud?).flat_map do |n|
      with_dock_number(n) do
        tag = { number_id: n.id, number_label: n.label, instance: n.instance, cloud: false }
        number_labelled(name).map { |chat| chat.merge(tag) }
      end
    rescue EvolutionApi::Error => e
      Rails.logger.warn("[WhatsappChats] #{n.label}: labelled chats not read: #{e.message}")
      []
    end
  end

  # Every linked number's groups for "All numbers"; a number whose gateway
  # fails is left out, as in #merged_index.
  def all_numbers_groups
    linked_numbers.reject(&:cloud?).flat_map do |n|
      with_dock_number(n) do
        tag = { number_id: n.id, number_label: n.label, instance: n.instance, cloud: false }
        number_groups.map { |g| g.merge(tag) }
      end
    rescue EvolutionApi::Error => e
      Rails.logger.warn("[WhatsappChats] #{n.label}: groups not read: #{e.message}")
      []
    end.sort_by { |g| g[:name].downcase }
  end

  # Runs the block as if the dock were on number: #gateway and everything
  # keyed by its instance (contacts, LID phones, read marks) follow it.
  def with_dock_number(number)
    saved = [@dock_number, @gateway]
    @dock_number = number
    @gateway = nil
    yield
  ensure
    @dock_number, @gateway = saved
  end

  # The dock number's chats, named from its contacts and the CRM, a person's
  # LID and phone chats merged (WhatsappInbox.chats).
  # raw: the number's findChats, when the caller has it already (merged_index).
  def dock_chats(raw = nil)
    raw ||= WhatsappChatList.fetch(gateway)
    known = contacts
    # Evolution's own LID → phone answers win over the contacts match.
    phones = WhatsappInbox.contact_lid_phones(known).merge(lid_phones(WhatsappInbox.unresolved_lids(raw)))
    last = raw.filter_map { |chat| chat['lastMessage'] }
    people = people_labels(last, known: known)
    WhatsappInbox.chats(raw, known, lid_phones: phones, crm_names: crm_names(raw, phones), people: people,
                                    group_names: group_names(raw), saved_names: saved_names(last))
  end

  # The names saved in the number's phone (WhatsappPhonebook), after noting
  # what raws (messages just read) show people call themselves. None for an
  # official number, which has no phone. Never fails the list or the thread.
  def saved_names(raws = [])
    return {} if dock_number.cloud?

    WhatsappPhonebook.note_own(gateway.instance, raws)
    WhatsappPhonebook.names(gateway.instance)
  rescue StandardError => e
    Rails.logger.warn("[WhatsappChats] saved names not read: #{e.class}: #{e.message}")
    {}
  end

  # The groups' subjects as WhatsApp gives them now (WhatsappGroupNames):
  # Evolution's list has none for some and an old one for any renamed since.
  # Never fails the list: such a group keeps Evolution's name, or "Group".
  def group_names(raw)
    WhatsappGroupNames.for(gateway, WhatsappInbox.group_jids(raw))
  rescue StandardError => e
    Rails.logger.warn("[WhatsappChats] group names not read: #{e.class}: #{e.message}")
    {}
  end

  # An album's photos and videos (associatedChildMessage), kept from the
  # thread for #file: Evolution's download finds a message by id but cannot
  # unwrap that wrapper ("The message is not of the media type"), so it is
  # handed the item itself (EvolutionApi#media stored:). Kept a week; the
  # thread keeps it fresh whenever it is opened.
  ALBUM_ITEM_TTL = 7.days

  def remember_album_items(raws)
    raws.each do |raw|
      inner = raw.dig('message', 'associatedChildMessage', 'message')
      id = raw.dig('key', 'id').to_s
      next unless inner.is_a?(Hash) && id.present?

      WhatsappCache.store.write(album_item_key(id), { 'key' => raw['key'], 'message' => inner.except('messageContextInfo') },
                        expires_in: ALBUM_ITEM_TTL)
    end
  rescue StandardError => e
    Rails.logger.warn("[WhatsappChats] album items not kept: #{e.class}: #{e.message}")
  end

  def album_item_key(id)
    "whatsapp-album-item/#{gateway.instance}/#{id}"
  end

  # WhatsappMentions.labels for the people in raws (messages): group senders
  # and @mentions, each by CRM name, number or WhatsApp name. A LID's number comes from the
  # contacts, the ones kept from earlier messages and the gateway
  # (#lid_phones). Never fails the thread or the list: the digits stay.
  def people_labels(raws, known: nil)
    jids = WhatsappMentions.jids(raws)
    return {} if jids.empty?

    known ||= contacts
    lids = jids.select { |jid| jid.end_with?('@lid') }
    phones = WhatsappInbox.contact_lid_phones(known).slice(*lids).merge(lid_phones(lids))
    numbers = jids.filter_map { |jid| WhatsappInbox.phone_of(jid) || phones[jid] }.uniq
    WhatsappMentions.labels(jids, lid_phones: phones, names: WhatsappInbox.contact_names(known),
                                  crm_names: crm_names_for(numbers), saved: saved_names(raws))
  rescue StandardError => e
    Rails.logger.warn("[WhatsappChats] people not named: #{e.class}: #{e.message}")
    {}
  end

  # The list's "not receiving" banner: { since:, label: } when the number
  # shows Linked but nothing has come in for WhatsappHealth::QUIET_AFTER
  # (since: nil when nothing in its whole window), else nil. Cached briefly:
  # the list is polled.
  def quiet_notice
    number = dock_number
    return if number.nil? || number.cloud?

    WhatsappCache.store.fetch("whatsapp-health/quiet/#{number.id}", expires_in: 5.minutes) do
      status = WhatsappHealth.for([number], { number.instance => { state: 'open' } })[number.id]
      if status&.quiet?
        { since: status.last_in&.iso8601, label: number.label }
      elsif status&.lagging?
        # Receiving, but only held-back messages, hours late.
        { since: status.on_time_at&.iso8601, label: number.label, late: true }
      end
    end
  rescue StandardError => e
    Rails.logger.warn("[WhatsappChats] health not read: #{e.class}: #{e.message}")
    nil
  end

  def lid_cache_key(lid)
    "whatsapp-lid/#{gateway.instance}/#{lid}"
  end

  def gateway
    @gateway ||= dock_number.gateway
  end

  # The number the dock reads and sends from: the user's own
  # (WhatsappNumber.pick_for: the one they are assigned to), or for a super
  # admin whichever ?wa_number= names, so they can go through each of the
  # company's numbers.
  def dock_number
    @dock_number ||= lead_origin_number || whatsapp_number(params[:wa_number], choose_any: all_inboxes?)
  end

  # For a user without every number: ?wa_number= may still name the number
  # one of their own leads first wrote to (#came_in_on), so that lead's chat
  # is read and answered there, the chat the customer started. Only for a
  # request about that lead: ?jid=/?alt[]= or ?number= is its phone. Reads
  # phone addresses only: a LID's phone needs #gateway, which needs this.
  def lead_origin_number
    return if all_inboxes? || params[:wa_number].blank?

    pick = whatsapp_numbers.find { |n| n.id == params[:wa_number].to_i }
    return if pick.nil? || pick == WhatsappNumber.pick_for(whatsapp_numbers, current_user)

    phone = [params[:jid], *Array(params[:alt])].filter_map { |j| WhatsappInbox.phone_of(j.to_s) }.first ||
            WhatsappShare.normalize_phone(params[:number]).presence
    return unless phone && lead_number(phone)

    pick if came_in_on([phone])&.id == pick.id
  end

  # For index: { number: { id:, label: } }, plus for a super admin with more
  # than one number, numbers: [{ id:, label:, phone:, linked: }] for the dock's
  # switcher, which also offers "All numbers" (#merged_index). One gateway call
  # covers every number's state.
  def number_choice
    # cloud: an official number, whose composer needs a template outside the
    # 24-hour window (#messages' cloud.window_open).
    # phone_contacts: Save contact can also save to the phone (QR-linked
    # numbers only; the dock checks the chat's own number).
    choice = { number: { id: dock_number.id, label: dock_number.label, cloud: dock_number.cloud? },
               phone_contacts: WhatsappPhoneContacts.enabled? }
    return choice unless all_inboxes? && whatsapp_numbers.size > 1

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

  # A whole number's chat list: every number for a super admin, the number
  # they are assigned to for anyone else (see the top of this file).
  def inbox_user?
    all_inboxes? || own_inbox_number.present?
  end

  def all_inboxes?
    self.class.allowed?(current_user)
  end

  # The number this user is assigned to, or nil. Its id is the dock's number
  # for them (WhatsappNumber.pick_for puts the assigned number first).
  def own_inbox_number
    return @own_inbox_number if defined?(@own_inbox_number)

    @own_inbox_number = current_user && whatsapp_numbers.find { |n| n.assigned_user_ids.include?(current_user.id) }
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
    found = WhatsappCache.store.fetch(key, expires_in: 5.minutes) do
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
      WhatsappCache.store.write(lid_cache_key(lid), number, expires_in: 30.days)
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

    recount = [] # [chat, read until]
    chats.each do |chat|
      next unless chat[:unread].to_i.positive?

      read_until = WhatsappReadMarks.read_until(marks, chat[:jids])
      next unless read_until

      last_at = Time.zone.parse(chat[:at].to_s)&.to_i
      if last_at && last_at <= read_until
        chat[:unread] = 0
      elsif recount.size < RECOUNT_LIMIT
        recount << [chat, read_until]
      end
    end
    return chats if recount.empty?

    # The recounted chats' latest messages, all asked of the gateway at once.
    latest = each_jid(recount.flat_map { |chat, _| chat[:jids] }.uniq) { |jid| gateway.messages(jid, per: 20) }
    recount.each do |chat, read_until|
      newer = chat[:jids].flat_map { |jid| latest[jid] }.uniq { |m| m.dig('key', 'id') }
                         .count { |m| m.dig('key', 'fromMe') != true && m['messageTimestamp'].to_i > read_until }
      chat[:unread] = [chat[:unread], newer].min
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
  # when this user can send now, else { reason: }. A reply goes out by default
  # from the number the lead first wrote to (@came_in_on), so the customer
  # hears back on the chat they started; otherwise from the user's own number
  # (WhatsappNumber.pick_for), as in the dock. A super admin may pick any
  # linked number, anyone else their own or the one the lead wrote to
  # (choices, sent back as ?wa_number=; see #lead_origin_number).
  def send_options(gateway_state)
    return { reason: 'WhatsApp is not set up on this server.' } if gateway_state == 'not_configured'

    own = WhatsappNumber.pick_for(whatsapp_numbers, current_user)
    allowed = [own&.id, @came_in_on&.id].compact
    choices = all_inboxes? ? linked_numbers : linked_numbers.select { |n| allowed.include?(n.id) }
    if choices.empty?
      return { reason: own ? "Your WhatsApp number “#{own.label}” is not linked. Link it under Settings → WhatsApp." : 'No WhatsApp number is linked.' }
    end

    to = lead_phones(@lead, fields: %i[mobile])
    return { reason: 'This lead has no mobile number to message.' } if to.empty?

    from = choices.find { |n| n.id == @came_in_on&.id } || choices.find { |n| n.id == own&.id } || choices.first
    { from: number_shape(from), choices: choices.map { |n| number_shape(n) }, to: to }
  end

  def number_shape(number)
    { id: number.id, label: number.label, phone: number.phone }
  end

  # WhatsappNumber.came_in_on among this company's numbers.
  def came_in_on(phones)
    WhatsappNumber.came_in_on(whatsapp_delivery_company, phones, whatsapp_numbers)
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

  # One page of a person's thread from every address it is filed under. WhatsApp
  # files a contact under their phone and under a private LID ("1800…@lid"):
  # their own messages carry both (key.remoteJid + remoteJidAlt), but the
  # replies typed on the company's phone are often filed under the LID alone.
  # Asked for the phone only, the thread would show one side of the talk.
  # So the LID is found -- from the app's saved copy (WhatsappMessage), or
  # from the page's own messages -- and read too. [pages, addresses read].
  MAX_THREAD_JIDS = 4

  def thread_pages(page, per: MESSAGES)
    jids = (@jids | saved_lids(@jids)).first(MAX_THREAD_JIDS)
    pages = each_jid(jids) { |jid| gateway.messages(jid, page: page, per: per) }
    found = (linked_lids(pages.values.flatten(1), jids) - jids).first(MAX_THREAD_JIDS - jids.size)
    pages.merge!(each_jid(found) { |jid| gateway.messages(jid, page: page, per: per) })
    [pages.values, jids + found]
  end

  # The thread back to time (unix) and a little before it, for a message the
  # search found: [pages of MESSAGES that is, lists, addresses read], so
  # "Load earlier messages" goes on from there. Sized by the app's own copy,
  # then once more at the most when the gateway holds more than that
  # (reactions and edits are records too). An older message than JUMP_PAGES
  # reach is not in the reply; the dock says so.
  JUMP_PAGES = 50
  JUMP_CONTEXT = 20

  def thread_through(time)
    newer = WhatsappMessage.where(instance: dock_number.instance, remote_jid: @jids | saved_lids(@jids))
                           .where(sent_at: Time.zone.at(time)..).group(:remote_jid).count.values.max.to_i
    if @jids.any? { |jid| jid.end_with?('@g.us') } && WhatsappGroupMessage.table_exists?
      newer = WhatsappGroupMessage.where(instance: dock_number.instance, remote_jid: @jids, sent_at: Time.zone.at(time)..).count
    end
    count = ((newer + JUMP_CONTEXT) / MESSAGES.to_f).ceil.clamp(1, JUMP_PAGES)
    loop do
      per = count * MESSAGES
      lists, jids = thread_pages(1, per: per)
      reached = lists.all? { |list| list.size < per || list.map { |m| m['messageTimestamp'].to_i }.min < time }
      return [count, lists, jids] if reached || count == JUMP_PAGES

      count = JUMP_PAGES
    end
  end

  # { jid => yield(jid) }, the gateway asked for every jid at once rather
  # than one after another: each findMessages costs Evolution a scan of its
  # whole message table (doc/evolution-message-indexes.sql), so a thread under
  # a phone and a LID waited for two in turn. An official number's "gateway"
  # is the app's own database (WhatsappCloudApi#messages), which a new thread
  # would read without the request's tenant connection: asked in turn.
  # A gateway error in any of them is raised here, as before.
  def each_jid(jids, &block)
    return jids.to_h { |jid| [jid, block.call(jid)] } if jids.size < 2 || dock_number.cloud?

    gateway # memoized before the threads share it
    threads = jids.map do |jid|
      Thread.new do
        Thread.current.report_on_exception = false
        [jid, block.call(jid)]
      end
    end
    # The threads only make HTTP calls; let them load code meanwhile.
    ActiveSupport::Dependencies.interlock.permit_concurrent_loads { threads.map(&:value) }.to_h
  end

  # The LIDs this phone's messages were saved under before.
  def saved_lids(jids)
    phones = jids.filter_map { |jid| WhatsappInbox.phone_of(jid) }
    return [] if phones.empty? || jids.any? { |jid| jid.end_with?('@g.us') }

    WhatsappMessage.where(company: dock_number.company, instance: dock_number.instance, phone: phones)
                   .where('remote_jid LIKE ?', '%@lid').distinct.limit(2).pluck(:remote_jid)
  rescue StandardError => e
    Rails.logger.warn("[WhatsappChats] saved LIDs not read: #{e.class}: #{e.message}")
    []
  end

  # LIDs named beside one of jids in the messages' keys (remoteJid / remoteJidAlt).
  def linked_lids(raw, jids)
    return [] if jids.any? { |jid| jid.end_with?('@g.us') }

    raw.flat_map do |m|
      pair = [m.dig('key', 'remoteJid'), m.dig('key', 'remoteJidAlt')].map(&:to_s)
      pair.intersect?(jids) ? pair.select { |j| j.end_with?('@lid') && j.match?(WhatsappInbox::JID) } : []
    end.uniq
  end

  def raw_messages(per: MESSAGES)
    each_jid(@jids) { |jid| gateway.messages(jid, per: per) }.values.flatten(1)
  end

  # The phones of the chats' private LIDs. A phone once learnt stays for a
  # month; a miss is asked again after 15 minutes, as Evolution learns phones
  # from new messages.
  def lid_phones(lids)
    return {} if lids.empty?

    keys = lids.to_h { |lid| [lid, lid_cache_key(lid)] }
    cached = WhatsappCache.store.read_multi(*keys.values)
    found = keys.filter_map { |lid, k| [lid, cached[k]] if cached.key?(k) }.to_h
    missing = lids - found.keys
    if missing.any?
      fresh = gateway.lid_phones(missing)
      missing.each do |lid|
        WhatsappCache.store.write(keys[lid], fresh[lid] || '', expires_in: fresh[lid] ? 30.days : 15.minutes)
        found[lid] = fresh[lid] || ''
      end
    end
    found.reject { |_, phone| phone.blank? }
  rescue EvolutionApi::Error
    {}
  end

  # CRM names for the chats' phones, cached briefly: the list is polled.
  def crm_names(raw, phones)
    crm_names_for(raw.filter_map { |r| WhatsappInbox.phone_for(r, phones) })
  end

  def crm_names_for(numbers)
    numbers = numbers.uniq.sort
    return {} if numbers.empty?

    # The version moves on when a lead is made from a chat (WhatsappLeadMaker.crm_changed!).
    version = WhatsappLeadMaker.crm_version(whatsapp_delivery_company)
    WhatsappCache.store.fetch("whatsapp-crm-names/#{whatsapp_delivery_company}/v#{version}/#{Digest::SHA1.hexdigest(numbers.join(','))}",
                      expires_in: 5.minutes) do
      # Contacts saved from the dock ride along as "contact:<tail>"
      # (WhatsappInbox.chat), so they name the chat without counting as a lead.
      WhatsappInbox.crm_names(numbers)
                   .merge(WhatsappContact.names_for(whatsapp_delivery_company, numbers).transform_keys { |t| "contact:#{t}" })
    end
  end

  # Names change rarely and the list is polled, so the contacts are cached.
  # A failed lookup only costs the names, not the chat list.
  def contacts
    self.class.cached_contacts(gateway)
  rescue EvolutionApi::Error
    []
  end

  def self.cached_contacts(gateway)
    WhatsappCache.store.fetch("whatsapp-contacts/#{gateway.instance}", expires_in: 10.minutes) do
      gateway.contacts.map { |c| c.slice('remoteJid', 'pushName', 'profilePicUrl') }
    end
  end

  def render_error(message, status)
    render json: { error: message }, status: status
  end

  # Every number's chats: super admins and developers, and everyone in a
  # company that turned on "Everyone sees every chat" on Settings → WhatsApp
  # (WhatsappSetting#share_all_chats).
  def self.allowed?(user)
    return false if user.blank?
    return true if user.super_admin? || user.developer?

    WhatsappSetting.share_all_chats?(Thread.current[:ar_connection_key].to_s.presence || Rails.env)
  rescue ActiveRecord::ActiveRecordError => e
    # A page must never fail over this (e.g. a database not migrated yet).
    Rails.logger.warn("[WhatsappChats] allowed?: #{e.class}: #{e.message}")
    false
  end

  # A whole number's chats: .allowed?, or assigned to one of the company's
  # numbers (.own_number). Gates Inbox → WhatsApp in the sidebar, the leads
  # page's WhatsApp button and the dock's chat list (whatsapp_chats/_dock
  # lead_only:), so they agree with #inbox_user?.
  def self.inbox?(user)
    allowed?(user) || own_number(user).present?
  end

  # The current company's number user is assigned to on Settings → WhatsApp,
  # or nil. Read on every page (the sidebar's cache key), so once a request.
  def self.own_number(user)
    return if user.blank?

    company = Thread.current[:ar_connection_key].to_s.presence || Rails.env
    memo = (RequestStore.store[:whatsapp_own_numbers] ||= {})
    key = [company, user.id]
    return memo[key] if memo.key?(key)

    memo[key] = WhatsappNumber.for_company_key(company).order(:id).to_a
                              .find { |n| n.assigned_user_ids.include?(user.id) }
  rescue ActiveRecord::ActiveRecordError => e
    # A page must never fail over this (e.g. a database not migrated yet).
    Rails.logger.warn("[WhatsappChats] own_number: #{e.class}: #{e.message}")
    nil
  end
end
