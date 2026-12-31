# frozen_string_literal: true

# One at a time per phone number while a lead is looked up and made.
#
# "Is this number already a lead? No, make one" is two steps, and two
# processes (the webhook's job on Sidekiq, a form post or the inbox's "Create
# lead" button on the web server) could both get "no" before either had saved.
# A MySQL named lock closes that gap across every process on the database;
# Redis claims and ActiveJobTenantLock only cover one path or one process.
#
#   LeadPhoneLock.hold('+92 300 1234567') { look up, then create }
#
# Take it outside the transaction that saves: the lock has to outlive the
# commit, and a lookup inside an older transaction would not see the other
# process's lead. Safe to nest for the same number (MySQL counts holds).
#
# Best effort: a number with no 10-digit tail, or a lock not free within WAIT,
# goes ahead without it. A possible duplicate is better than a lost lead.
module LeadPhoneLock
  WAIT = 10 # seconds

  module_function

  def hold(phone)
    tail = LeadIntake.phone_tail(phone)
    return yield unless tail

    conn = Lead.connection
    # MySQL's names are server-wide, at most 64 characters.
    name = conn.quote("lead:#{conn.current_database.to_s.last(45)}:#{tail}")
    held = conn.select_value("SELECT GET_LOCK(#{name}, #{WAIT})").to_i == 1
    Rails.logger.warn("[LeadPhoneLock] …#{tail.last(4)} not free after #{WAIT}s, going ahead") unless held
    begin
      yield
    ensure
      conn.select_value("SELECT RELEASE_LOCK(#{name})") if held
    end
  end
end
