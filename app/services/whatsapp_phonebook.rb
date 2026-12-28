# frozen_string_literal: true

# The names saved in each linked phone's address book, for titling chats the
# way the phone does. Evolution 2.3.7 tells them once: when the number is
# linked, and when a contact is saved, renamed or removed on the phone. Its
# own Contact table is no use for them, as every message from a person
# overwrites their name there with the one they gave themselves (messages.
# upsert). So they are taken from its contacts.upsert webhook and kept here.
#
# That event has two shapes (read in 2.3.7's bundle, 2026-12-21):
#
#   a list    from the phone: the address book, but at linking also the
#             history's list of the names people gave themselves
#   one hash  from a message: the sender's own name, never a saved one
#
# A list does not say which of its two kinds it is. A list of one is a contact
# just changed on the phone, and is taken as saved. Of a longer one, a name
# counts as saved until the person is seen calling themselves that (.note_own),
# in the messages the dock reads or the webhook brings. So somebody saved by
# exactly their own WhatsApp name still shows as a number with "~Name".
#
# One small JSON file per instance under storage/, as WhatsappReadMarks:
#   { jid => { 'n' => names told, 'own' => names they use, 'sure' => true } }
module WhatsappPhonebook
  EVENT = 'contacts.upsert'
  OWN_KEPT = 5

  module_function

  def dir
    Rails.env.test? ? Rails.root.join('tmp', 'whatsapp_phonebook_test') : Rails.root.join('storage', 'whatsapp', 'phonebook')
  end

  def path(instance)
    dir.join("#{instance.to_s.gsub(/[^A-Za-z0-9_-]/, '')}.json")
  end

  # { jid => saved name }
  def names(instance)
    book(instance).each_with_object({}) do |(jid, entry), out|
      name = entry['sure'] ? entry['n'].first : (entry['n'] - entry['own']).first
      out[jid] = name if name
    end
  end

  # From WhatsappEventsEndpoint, for every webhook body.
  def changed(instance, body)
    case body['event'].to_s
    when EVENT
      remember(instance, body['data']) if body['data'].is_a?(Array)
    when 'messages.upsert'
      data = body['data']
      note_own(instance, Array.wrap(data.is_a?(Hash) && data.key?('messages') ? data['messages'] : data))
    end
  rescue StandardError => e
    Rails.logger.warn("[WhatsappPhonebook] #{instance}: names not kept: #{e.class}: #{e.message}")
  end

  # list: [{ 'remoteJid' =>, 'pushName' => the name, or the jid's digits for none }]
  def remember(instance, list)
    people = list.select { |c| c.is_a?(Hash) && person?(c['remoteJid'].to_s) }
    return if people.empty?

    update(instance) do |book|
      people.each do |c|
        jid = c['remoteJid']
        name = c['pushName'].to_s.strip.first(255)
        named = WhatsappInbox.real_name?(name, jid)
        entry = book[jid] || { 'n' => [], 'own' => [] }
        if list.one?
          named ? book[jid] = entry.merge('n' => [name], 'sure' => true) : book.delete(jid)
        elsif named && !entry['sure']
          book[jid] = entry.merge('n' => entry['n'] | [name])
        end
      end
    end
  end

  # The names people give themselves, from messages of theirs (Evolution's
  # records or webhook data): one the phone's list told too was not saved.
  def note_own(instance, raws)
    known = book(instance)
    return if known.empty?

    seen = Array(raws).flat_map { |raw| own_name(raw) }.uniq.select do |jid, name|
      known[jid] && !known[jid]['sure'] && known[jid]['own'].exclude?(name)
    end
    return if seen.empty?

    update(instance) do |book|
      seen.each { |jid, name| book[jid]['own'] = (book[jid]['own'] | [name]).last(OWN_KEPT) if book[jid] }
    end
  end

  # The number was unlinked: the next phone tells its own address book.
  def forget(instance)
    FileUtils.rm_f(path(instance))
  end

  # [[jid, name]] for each address a message gives its sender.
  def own_name(raw)
    key = raw['key'] if raw.is_a?(Hash)
    return [] unless key.is_a?(Hash) && key['fromMe'] != true

    name = raw['pushName'].to_s.strip
    fields = key['remoteJid'].to_s.end_with?('@g.us') ? %w[participant participantAlt] : %w[remoteJid remoteJidAlt]
    key.values_at(*fields).map(&:to_s).select { |jid| person?(jid) && WhatsappInbox.real_name?(name, jid) }
       .map { |jid| [jid, name] }
  end

  def person?(jid)
    jid.match?(WhatsappInbox::JID) && !jid.end_with?('@g.us')
  end

  # The file as read last, while it has not changed: the list is polled and
  # every message asks.
  def book(instance)
    file = path(instance)
    stat = File.stat(file)
    stamp = [stat.mtime.to_r, stat.size, stat.ino]
    kept = (@books ||= {})[file.to_s]
    return kept.last if kept && kept.first == stamp

    read = JSON.parse(File.read(file))
    @books = @books.merge(file.to_s => [stamp, read])
    read
  rescue JSON::ParserError, SystemCallError
    {}
  end

  # Yields the book to change, one writer at a time (Passenger runs several
  # processes), and swaps the new file in whole, so a reader never sees half.
  def update(instance)
    FileUtils.mkdir_p(dir)
    file = path(instance)
    File.open("#{file}.lock", File::RDWR | File::CREAT, 0o640) do |lock|
      lock.flock(File::LOCK_EX)
      book = begin
        JSON.parse(File.read(file))
      rescue JSON::ParserError, SystemCallError
        {}
      end
      yield book
      fresh = "#{file}.new"
      File.write(fresh, JSON.generate(book), perm: 0o640)
      File.rename(fresh, file)
    end
  end
end
