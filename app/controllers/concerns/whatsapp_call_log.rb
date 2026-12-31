# frozen_string_literal: true

# The WhatsApp dock's Calls tab, and the calls in a chat's thread
# (WhatsappCall): calls carried by the CRM, and those made or answered on the
# number's own phone (WhatsappPhoneCalls).
#
#   GET calls[?filter=missed][&q=][&before=]  { calls: [...], next: }
#     the number's calls (every number's in "All numbers"), newest first, PER
#     at a time; next is the before: of the page after, null on the last.
#     Each: { id:, direction:, outcome:, video:, at:, duration:, by:, on_phone:,
#     recording_url:, number_id:, number_label:, chat: } where outcome is
#     WhatsappCall#outcome, by the CRM user on the call, on_phone that it was
#     made or answered on the phone, and chat who it was with, as the chat
#     list has them (WhatsappInbox.chat). The whole inbox only.
module WhatsappCallLog
  extend ActiveSupport::Concern

  PER = 50
  THREAD_CALLS = 200

  def call_log
    return render_error('Only the whole inbox has the call log.', :forbidden) unless inbox_user?

    numbers = listed_numbers
    found = calls_before(calls_matching(WhatsappCall.where(instance: numbers.map(&:instance)), numbers))
            .order(created_at: :desc, id: :desc).limit(PER + 1).to_a
    calls = found.first(PER)
    render json: { calls: call_rows(calls, numbers),
                   next: (found.size > PER ? "#{calls.last.created_at.to_i}-#{calls.last.id}" : nil) }
  end

  private

  # The numbers the tab lists: the dock's, or in "All numbers" every one.
  def listed_numbers
    all_numbers? ? whatsapp_numbers : [dock_number]
  end

  def calls_matching(scope, numbers)
    if params[:filter] == 'missed'
      scope = scope.where(direction: 'inbound')
      scope = scope.where(status: 'missed').or(
        scope.where(status: %w[ringing answering], created_at: ..WhatsappCall::RING_FOR.ago)
      )
    end
    term = params[:q].to_s.squish.first(80)
    return scope if term.blank?

    if term.match?(/\A[\d\s+()-]+\z/)
      digits = term.delete('^0-9').sub(/\A0+/, '')
      return digits.present? ? scope.where('phone LIKE ?', "%#{digits}%") : scope
    end
    named = scope.where('push_name LIKE ?', "%#{WhatsappCall.sanitize_sql_like(term)}%")
    named = named.or(scope.where(phone: phones_named(term, numbers)))
    named.or(scope.where(remote_jid: groups_named(term, numbers)))
  end

  # Called phones whose person the CRM, a saved contact or the number's phone
  # names like term.
  def phones_named(term, numbers)
    tails = crm_tails_named(term)
    called = WhatsappCall.where(instance: numbers.map(&:instance)).where.not(phone: nil).distinct.pluck(:phone)
    saved = numbers.reject(&:cloud?).flat_map do |n|
      WhatsappPhonebook.names(n.instance).select { |_, name| named_like?(name, term) }.keys
    end
    saved = saved.filter_map { |jid| WhatsappInbox.phone_of(jid) }.to_set
    called.select { |phone| tails.include?(phone.last(10)) || saved.include?(phone) }
  end

  def groups_named(term, numbers)
    numbers.reject(&:cloud?).flat_map do |n|
      jids = WhatsappCall.where(instance: n.instance).where('remote_jid LIKE ?', '%@g.us').distinct.pluck(:remote_jid)
      next [] if jids.empty?

      WhatsappGroupNames.cached(n.instance, jids).select { |_, name| named_like?(name, term) }.keys
    end
  end

  # ?before=<unix time>-<id>, as the last page's next: gave it.
  def calls_before(scope)
    at, id = params[:before].to_s[/\A\d{1,12}-\d{1,18}\z/]&.split('-')&.map(&:to_i)
    return scope unless at

    # created_at is kept to the second.
    at = Time.zone.at(at)
    scope.where(created_at: ...at).or(scope.where(created_at: at, id: ...id))
  end

  def call_rows(calls, numbers)
    people = numbers.to_h { |n| [n.instance, people_on(n, calls.select { |c| c.instance == n.instance })] }
    users = User.where(id: calls.flat_map { |c| [c.answered_by_user_id, c.started_by_user_id] }.compact.uniq)
                .index_by(&:id)
    by_instance = numbers.index_by(&:instance)
    calls.map do |call|
      number = by_instance[call.instance]
      chat = people[call.instance][call.jid] || { name: 'Unknown number', unknown: true, jid: nil, jids: [] }
      learn_phone(call, chat[:phone])
      user = users[call.inbound? ? call.answered_by_user_id : call.started_by_user_id]
      {
        id: call.call_id, direction: call.direction, outcome: call.outcome, video: call.video?,
        at: call.created_at.iso8601, duration: call.duration.to_i,
        by: (user_label(user) if user),
        on_phone: !number.cloud? && user.nil? && (!call.inbound? || call.outcome == 'answered'),
        recording_url: (whatsapp_chat_call_recording_path(call_id: call.call_id) if call.recording? && can_hear_recording?(call)),
        number_id: number.id, number_label: number.label,
        chat: chat.merge(number_id: number.id, number_label: number.label, instance: number.instance, cloud: number.cloud?)
      }
    end
  end

  # { address => who, as a chat-list entry } for rows (calls) on number.
  def people_on(number, rows)
    raws = rows.select(&:jid).group_by(&:jid).map do |jid, list|
      { 'remoteJid' => jid, 'pushName' => list.filter_map(&:push_name).first }
    end
    return {} if raws.empty?

    chats = begin
      with_dock_number(number) { dock_chats(raws) }
    rescue EvolutionApi::Error => e
      Rails.logger.info("[WhatsappChats] #{number.instance}: names not read: #{e.message.first(200)}")
      bare_chats(number, raws)
    end
    chats.each_with_object({}) do |chat, found|
      chat[:jids].each { |jid| found[jid] = chat.except(:preview, :last_id, :status, :at, :unread, :from_me) }
    end
  end

  # The gateway is down: who they are as far as the app itself knows.
  def bare_chats(number, raws)
    phones = raws.to_h { |raw| [raw['remoteJid'], WhatsappInbox.phone_of(raw['remoteJid'])] }
    names = WhatsappContact.names_for(number.company, phones.values.compact)
    raws.map do |raw|
      jid = raw['remoteJid']
      phone = phones[jid]
      name = names[phone.to_s.last(10)] || raw['pushName'].presence
      { jid: jid, jids: [jid], phone: phone, group: jid.end_with?('@g.us'), unknown: name.nil?,
        name: name || (phone ? "+#{phone}" : 'Unknown number') }
    end
  end

  # A call from a private LID whose phone is known by now: kept, and the call
  # gets the chat line and call log entry it could not have before.
  def learn_phone(call, phone)
    return if phone.blank? || call.phone.present? || call.group?

    call.update_columns(phone: phone, updated_at: Time.current)
    call.log if !call.open? && call.created_at > WhatsappPhoneCalls::RECENT.ago
  end

  # The calls among the thread's messages. Evolution keeps no calls; an
  # official number's are in the app's copy it reads already. raw: the page's
  # messages; more: there are older ones, so only calls since the oldest here.
  # The dock drops those a newer page has shown.
  def thread_calls(raw, jids, more)
    return [] if dock_number.cloud?

    scope = WhatsappCall.where(instance: dock_number.instance)
    phones = jids.filter_map { |jid| jid_phone(jid) }.uniq
    calls = scope.where(phone: phones.presence)
    calls = scope.where(remote_jid: jids) if phones.empty?
    oldest = raw.map { |m| m['messageTimestamp'].to_i }.select(&:positive?).min
    calls = calls.where(created_at: Time.zone.at(oldest)..) if more && oldest
    calls.order(created_at: :desc).limit(THREAD_CALLS).reject { |call| call.outcome == 'ongoing' || call.jid.nil? }
         .map(&:as_message_record)
  rescue ActiveRecord::ActiveRecordError => e
    Rails.logger.warn("[WhatsappChats] calls not read: #{e.class}: #{e.message}")
    []
  end
end
