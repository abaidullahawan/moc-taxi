# frozen_string_literal: true

# The chats archived in the WhatsApp dock, per company instance:
# { jid => unix time archived }. The dock lists them under "Archived" instead
# of in the chat list (WhatsappChatsController#archive, #index).
#
# Kept here because WhatsApp's own archive cannot be read: Evolution 2.3.7
# drops the archived flag from both history sync and its chats.update
# webhook, and stores no such column. A chat archived on the phone therefore
# still shows in the dock until it is archived there once; archiving in the
# dock also archives it on the phone (EvolutionApi#archive_chat), so the two
# agree from then on. As on WhatsApp, a new message does not unarchive it.
#
# One small JSON file per instance under storage/, as WhatsappReadMarks, for
# the same reasons: no migration across every tenant database, and a few
# bytes per chat. Writes take an exclusive lock (Passenger runs several
# processes).
module WhatsappArchive
  module_function

  def dir
    Rails.root.join('storage', 'whatsapp', 'archived')
  end

  def path(instance)
    dir.join("#{instance.to_s.gsub(/[^A-Za-z0-9_-]/, '')}.json")
  end

  # { jid => unix time }
  def for(instance)
    file = path(instance)
    File.file?(file) ? JSON.parse(File.read(file)) : {}
  rescue JSON::ParserError, SystemCallError
    {}
  end

  # Archives, or with archived: false unarchives, every address of one chat
  # (its LID and its phone, WhatsappInbox.chats :jids).
  def set!(instance, jids, archived:)
    jids = Array(jids).map(&:to_s).reject(&:blank?).uniq
    return if jids.empty?

    FileUtils.mkdir_p(dir)
    File.open(path(instance), File::RDWR | File::CREAT, 0o640) do |f|
      f.flock(File::LOCK_EX)
      marks = begin
        JSON.parse(f.read.presence || '{}')
      rescue JSON::ParserError
        {}
      end
      now = Time.current.to_i
      jids.each { |jid| archived ? marks[jid] = now : marks.delete(jid) }
      f.rewind
      f.write(JSON.generate(marks))
      f.flush
      f.truncate(f.pos)
    end
  end

  def archived?(marks, jids)
    Array(jids).any? { |jid| marks.key?(jid.to_s) }
  end
end
