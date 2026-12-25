# frozen_string_literal: true

# What the chat dock's search box finds besides chats, as WhatsApp's does:
# contacts with no chat yet, and messages by their text. Part of
# WhatsappChatsController; chats themselves are its #search.
#
#   GET search/messages?q=[&page=]  JSON { messages: [...], chats: [...], more: }
#
# Messages come from the app's own copy (WhatsappMessage, and
# WhatsappGroupMessage for groups), as Evolution cannot look for a text. What
# the gateway holds from before the copy was kept is copied by the first
# search on a number (WhatsappHistoryBackfillJob.for_search!).
module WhatsappMessageSearch
  extend ActiveSupport::Concern

  FOUND_MESSAGES = 30
  FOUND_PAGES = 50
  FOUND_CONTACTS = 20

  # messages: newest first, { id:, chat: (its jid in chats), text:, ts:, at:,
  # from_me:, status:, author: (who wrote it, in a group) }; chats: the chats they are in, as #index lists one,
  # for those the dock's own list does not hold. "All numbers": every linked
  # number's, each naming its number_id. The whole inbox only.
  def search_messages
    return render_error('Only the whole inbox can search messages.', :forbidden) unless inbox_user?

    term = params[:q].to_s.strip.first(80)
    numbers = all_numbers? ? linked_numbers : [dock_number].select { gateway_available? }
    empty = { messages: [], chats: [], more: false }
    return render json: empty if term.length < WhatsappChatsController::MIN_SEARCH || numbers.empty?

    page = params[:page].to_i.clamp(1, FOUND_PAGES)
    rows = matching_rows(numbers.map(&:instance), term, page)
    numbers.reject(&:cloud?).each_with_index { |n, i| WhatsappHistoryBackfillJob.for_search!(n, after: i) }
    more = rows.size > FOUND_MESSAGES && page < FOUND_PAGES
    by_instance = rows.first(FOUND_MESSAGES).group_by(&:instance)
    ready_to_search(numbers.select { |n| by_instance[n.instance] })
    found = numbers.filter_map { |n| messages_found(n, by_instance[n.instance]) if by_instance[n.instance] }
    render json: { messages: found.flat_map { |f| f[:messages] }.sort_by { |m| -m[:ts] },
                   chats: found.flat_map { |f| f[:chats] }, more: more }
  rescue ActiveRecord::StatementTimeout, ActiveRecord::QueryCanceled
    render_error('That took too long. Type more of the message.', :service_unavailable)
  rescue EvolutionApi::Error => e
    render_error(e.message, :service_unavailable)
  end

  private

  # Page page of the messages with term, one-to-one and group ones together,
  # newest first, and one more when there are more.
  def matching_rows(instances, term, page)
    models = [WhatsappMessage, WhatsappGroupMessage]
    keys = models.flat_map do |model|
      model.matching_keys(instances, term, limit: (page * FOUND_MESSAGES) + 1).map { |at, id| [at, id, model] }
    end
    keys = keys.sort_by { |at, id, _| [at, id] }.reverse.slice((page - 1) * FOUND_MESSAGES, FOUND_MESSAGES + 1) || []
    rows = models.to_h do |model|
      ids = keys.filter_map { |_, id, of| id if of == model }
      [model, ids.empty? ? {} : model.where(id: ids).select(*(model.column_names - %w[thumb])).index_by(&:id)]
    end
    keys.filter_map { |_, id, model| rows[model][id] }
  end

  # Several numbers' chat lists and contacts, when not kept yet, all asked of
  # the gateway at once: one after another they added up. One that fails is
  # asked again, and reported, in its turn.
  def ready_to_search(numbers)
    gateways = numbers.reject(&:cloud?).map(&:gateway)
    return if gateways.size < 2

    gateways.map do |g|
      Thread.new do
        WhatsappChatList.every(g, wait: false)
        self.class.cached_contacts(g)
      rescue EvolutionApi::Error
        nil
      end
    end.each(&:join)
  end

  # One number's rows as { messages:, chats: }, named as the list names them.
  def messages_found(number, rows)
    with_dock_number(number) do
      rows = without_deleted(on_this_phone(rows))
      next { messages: [], chats: [] } if rows.empty?

      raws = rows.uniq(&:remote_jid).map { |row| chat_record(row) }
      authors = group_authors(rows)
      tag = all_numbers? ? { number_id: number.id, number_label: number.label, instance: number.instance, cloud: number.cloud? } : {}
      chats = with_labels(mark_archived(dock_chats(raws))).map { |chat| chat.merge(tag) }
      messages = rows.filter_map do |row|
        chat = chats.find { |c| c[:jids].include?(row.remote_jid) }
        next unless chat

        { id: row.message_id, chat: chat[:jid], text: row.body.to_s, ts: row.sent_at.to_i, at: row.sent_at.iso8601,
          from_me: row.from_me, status: (row.status if row.from_me), author: authors[row.message_id],
          number_id: tag[:number_id] }.compact
      end
      { messages: messages, chats: chats }
    end
  end

  # { message id => who wrote it, as the thread names them }, for the group
  # messages among rows that are not ours.
  def group_authors(rows)
    raws = rows.select { |row| row.is_a?(WhatsappGroupMessage) && !row.from_me }.map { |row| chat_record(row)['lastMessage'] }
    return {} if raws.empty?

    people = people_labels(raws)
    raws.to_h { |raw| [raw.dig('key', 'id'), WhatsappInbox.author_of(raw, people)] }
  end

  # The row's chat as findChats would give it, for #dock_chats.
  def chat_record(row)
    sender = row.sender_jid if row.is_a?(WhatsappGroupMessage)
    alt = "#{row.phone}@s.whatsapp.net" if row.phone.present?
    { 'remoteJid' => row.remote_jid, 'unreadCount' => 0,
      'lastMessage' => {
        'key' => { 'id' => row.message_id, 'remoteJid' => row.remote_jid, 'remoteJidAlt' => alt, 'fromMe' => row.from_me,
                   'participant' => sender }.compact,
        'pushName' => row.push_name, 'messageTimestamp' => row.sent_at.to_i, 'status' => row.status,
        'message' => { 'conversation' => row.body.to_s }
      } }
  end

  # The copy outlives an Unlink, the gateway's store does not
  # (EvolutionApi#reset): a chat of the phone linked before is in none of the
  # number's chats, and must not come back through the search. A chat newer
  # than that kept list passes.
  def on_this_phone(rows)
    return rows if dock_number.cloud?

    chats = WhatsappChatList.every(gateway, wait: false)
    return rows if chats.size >= WhatsappChatList::EVERY

    jids = chats.to_set { |c| c['remoteJid'].to_s }
    phones = chats.filter_map { |c| WhatsappInbox.phone_for(c) }.to_set
    recent = [WhatsappChatList::EVERY_TTL.ago, WhatsappChatList.every_read_at(gateway.instance)].min
    rows.select { |r| jids.include?(r.remote_jid) || phones.include?(r.phone) || r.sent_at > recent }
  end

  # Without our own messages deleted from the dock (#unsend).
  def without_deleted(rows)
    keys = rows.select(&:from_me).to_h { |r| [r.message_id, change_key(r.message_id)] }
    return rows if keys.empty?

    changes = WhatsappCache.store.read_multi(*keys.values)
    rows.reject { |r| changes.dig(keys[r.message_id], :deleted) }
  end

  # People named like words (or whose number has digits) with no chat on the
  # dock's number, to start one: [{ name:, phone: }]. From the phone's
  # address book, the contacts saved from the dock, and the leads this user
  # may see. chatted: the last 10 digits of every number with a chat.
  def contacts_found(term, digits, chatted)
    found = {}
    add = lambda do |phone, name|
      tail = phone.to_s.last(10)
      found[tail] ||= { name: name, phone: phone } if tail.length == 10 && name.present? && chatted.exclude?(tail)
    end
    saved_contacts_like(term, digits).each { |phone, name| add.call(phone, name) }
    saved_names.each do |jid, name|
      phone = WhatsappInbox.phone_of(jid)
      add.call(phone, name) if phone && (digits ? phone.include?(digits) : named_like?(name, term))
    end
    leads_like(term).each { |lead| lead_phones(lead, fields: %i[mobile]).each { |phone| add.call(phone, lead.name) } } unless digits
    found.values.sort_by { |c| c[:name].downcase }.first(FOUND_CONTACTS)
  end

  def saved_contacts_like(term, digits)
    scope = WhatsappContact.where(company: whatsapp_delivery_company)
    scope = digits ? scope.where('phone LIKE ?', "%#{digits}%") : WhatsappContact.with_words(scope, :name, term)
    scope.order(:name).limit(FOUND_CONTACTS * 3).pluck(:phone, :name)
  end

  def leads_like(term)
    WhatsappContact.with_words(get_leads_scope_for_role, :name, term).includes(:contact).order(id: :desc).limit(FOUND_CONTACTS * 3)
  end

  # Whether name has every word of term, in any order, as WhatsApp matches:
  # "khan ali" finds "Ali Raza Khan". Case and accents do not count.
  def named_like?(name, term)
    folded = fold_name(name)
    fold_name(term).split.all? { |word| folded.include?(word) }
  end

  def fold_name(text)
    text.to_s.unicode_normalize(:nfkd).gsub(/\p{Mn}/, '').downcase
  end
end
