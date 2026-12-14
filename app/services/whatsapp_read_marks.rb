# frozen_string_literal: true

# What the WhatsApp dock has read, per company instance: { jid => unix time of
# the newest message read }.
#
# Evolution's unread count (Chat.unreadMessages, WhatsappInbox.chats :unread)
# only goes down when WhatsApp reports messages read on the phone. Marking a
# chat read through the API (WhatsappChatsController#read) sends the receipt
# but never updates Evolution's own count, so a chat read in the dock came
# back unread on the next list load. The dock's reads are kept here instead,
# and WhatsappChatsController#index counts only what arrived after them.
#
# One small JSON file per instance under storage/ (shared across deploys), not
# a table: every tenant database would need the migration, and the records
# are a few bytes per chat. Writes take an exclusive lock, as Passenger runs
# several processes.
module WhatsappReadMarks
  # Older marks than this are dropped on write; a chat read that long ago has
  # had its unread count settled by WhatsApp itself many times over.
  KEEP = 180.days

  module_function

  def dir
    Rails.root.join('storage', 'whatsapp', 'read_marks')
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

  # Records that every message in jids up to time has been read.
  def mark!(instance, jids, time)
    time = time.to_i
    jids = Array(jids).map(&:to_s).reject(&:blank?).uniq
    return if time <= 0 || jids.empty?

    FileUtils.mkdir_p(dir)
    File.open(path(instance), File::RDWR | File::CREAT, 0o640) do |f|
      f.flock(File::LOCK_EX)
      marks = begin
        JSON.parse(f.read.presence || '{}')
      rescue JSON::ParserError
        {}
      end
      jids.each { |jid| marks[jid] = [marks[jid].to_i, time].max }
      cutoff = (Time.current - KEEP).to_i
      marks.reject! { |_, t| t.to_i < cutoff }
      f.rewind
      f.write(JSON.generate(marks))
      f.flush
      f.truncate(f.pos)
    end
  end

  # The newest read time across a chat's addresses (a LID and a phone).
  def read_until(marks, jids)
    Array(jids).filter_map { |jid| marks[jid] }.max
  end
end
