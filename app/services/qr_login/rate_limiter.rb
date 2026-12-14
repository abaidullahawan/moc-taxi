# frozen_string_literal: true

module QrLogin
  # Fixed-window request counters per IP for the public QR endpoints.
  #
  # Its own file store, not Rails.cache: ApplicationRecord.set_connection calls
  # Rails.cache.clear on every tenant switch, which would reset the counters
  # many times a minute, and development runs :null_store unless caching is
  # toggled on, where nothing would ever be counted. A file store is shared by
  # every app process on the box, so the limit holds across Passenger workers.
  # It sits outside tmp/cache on purpose: the default Rails.cache is a file
  # store rooted there, and its #clear deletes every subdirectory.
  #
  # The increment is read-then-write, so two processes can occasionally both
  # count the same number. That lets a burst run one or two over the limit; it
  # cannot let a client run unthrottled.
  module RateLimiter
    LIMITS = {
      create: [10, 60],  # new sign-in codes: one every 2 minutes is normal
      status: [90, 60],  # polling every 2s from up to three tabs
      claim:  [20, 60],
      lookup: [20, 60]   # short-code lookups and link-confirm pages
    }.freeze

    module_function

    # true if the request may proceed; counts it either way.
    def allow?(action, ip)
      limit, period = LIMITS.fetch(action)
      window = Time.now.to_i / period
      key = "qr:#{action}:#{ip}:#{window}"

      count = store.increment(key, 1, expires_in: period * 2)
      if count.nil?
        store.write(key, 1, expires_in: period * 2)
        count = 1
      end
      count <= limit
    end

    def retry_after(action)
      period = LIMITS.fetch(action).last
      period - (Time.now.to_i % period)
    end

    def store
      @store ||= ActiveSupport::Cache::FileStore.new(Rails.root.join('tmp', 'qr_login_rate'))
    end
  end
end
