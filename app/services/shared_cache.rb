# frozen_string_literal: true

# A small cache for entries that are the same whatever company a request is
# for -- the WhatsApp gateway's linked numbers, a lead phone's history sync
# (WhatsappHistoryJob) -- kept in Redis through Sidekiq's connection, like
# WhatsappAutoLead's claims.
#
# Not Rails.cache: ApplicationRecord.set_connection empties Rails.cache each
# time the worker switches company, and with one web worker serving every
# company that was about one request in three on production (2026-11-19), so
# an entry rarely lived more than a few seconds. There the card's "already
# queued" claims vanished, every poll queued another top-up and read the
# gateway again. Here every process (web and Sidekiq) sees the same entries
# until they expire.
#
# Values go through JSON, so a Hash comes back with String keys. A Redis that
# cannot be reached reads as empty and drops writes.
module SharedCache
  PREFIX = 'moc:cache:'

  module_function

  def read(key)
    raw = redis { |r| r.get(PREFIX + key) }
    raw && JSON.parse(raw)
  end

  # true when stored; false when unless_exist and the key is already there.
  def write(key, value, expires_in:, unless_exist: false)
    options = { ex: expires_in.to_i }
    options[:nx] = true if unless_exist
    redis { |r| r.set(PREFIX + key, JSON.generate(value), **options) } == 'OK'
  end

  def exist?(key)
    redis { |r| r.exists(PREFIX + key) }.to_i.positive?
  end

  def delete(key)
    redis { |r| r.del(PREFIX + key) }
  end

  def fetch(key, expires_in:)
    found = read(key)
    return found unless found.nil?

    value = yield
    write(key, value, expires_in: expires_in)
    value
  end

  def redis(&block)
    Sidekiq.redis(&block)
  rescue RedisClient::Error => e
    Rails.logger.warn("[SharedCache] #{e.class}: #{e.message}")
    nil
  end
end
