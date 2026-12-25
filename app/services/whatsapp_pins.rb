# frozen_string_literal: true

# The chats a user pinned to the top of the WhatsApp dock's list, per company
# instance: { user id => [{ "jids" => [every address of the chat], "at" =>
# unix time pinned }] }, at most MAX a user on a number, as on WhatsApp.
#
# The dock's own, and each user's own: Evolution 2.3.7 has no call to pin a
# chat on the phone (only archive and mark unread), and several people read
# one number, so one person's pins would push the others' chats about.
#
# One small JSON file per instance under storage/, as WhatsappArchive, for the
# same reasons: no migration across every tenant database, and a few bytes
# per chat. Writes take an exclusive lock (Passenger runs several processes).
module WhatsappPins
  MAX = 3

  # Pinning a chat past MAX.
  class Full < StandardError; end

  module_function

  def dir
    Rails.root.join('storage', 'whatsapp', 'pinned')
  end

  def path(instance)
    dir.join("#{instance.to_s.gsub(/[^A-Za-z0-9_-]/, '')}.json")
  end

  # [{ "jids" => [...], "at" => unix time }], newest pin first.
  def for(instance, user_id)
    file = path(instance)
    return [] unless File.file?(file)

    Array(JSON.parse(File.read(file))[user_id.to_s]).sort_by { |pin| -pin['at'].to_i }
  rescue JSON::ParserError, SystemCallError
    []
  end

  # When the chat with these addresses was pinned (unix time), or nil.
  def pinned_at(pins, jids)
    jids = Array(jids).map(&:to_s)
    pins.find { |pin| (Array(pin['jids']) & jids).any? }&.dig('at')
  end

  # Pins (or with pinned: false unpins) the chat with these addresses for the
  # user. Returns when it was pinned, or nil. Raises Full past MAX.
  def set!(instance, user_id, jids, pinned:)
    jids = Array(jids).map(&:to_s).reject(&:blank?).uniq
    return if jids.empty?

    FileUtils.mkdir_p(dir)
    File.open(path(instance), File::RDWR | File::CREAT, 0o640) do |f|
      f.flock(File::LOCK_EX)
      all = begin
        JSON.parse(f.read.presence || '{}')
      rescue JSON::ParserError
        {}
      end
      mine = Array(all[user_id.to_s])
      kept = mine.find { |pin| (Array(pin['jids']) & jids).any? }
      others = mine - [kept]
      at = nil
      if pinned
        raise Full if others.size >= MAX

        # Already pinned: keeps its place, with every address it has now.
        at = kept ? kept['at'].to_i : Time.current.to_i
        others << { 'jids' => (Array(kept&.dig('jids')) | jids), 'at' => at }
      end
      others.empty? ? all.delete(user_id.to_s) : all[user_id.to_s] = others
      f.rewind
      f.write(JSON.generate(all))
      f.flush
      f.truncate(f.pos)
      at
    end
  end
end
