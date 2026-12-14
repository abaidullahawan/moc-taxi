# frozen_string_literal: true

# Receives the once-a-minute heartbeat from layouts/shared/_crm_time_heartbeat
# and credits the current user with a minute of CRM time.
#
# The client only pings while the tab is visible and the user has interacted
# recently; the server does not trust it beyond that. A ping arriving less than
# MIN_GAP seconds after the last accepted one adds nothing, so a second open
# tab (or a tampered interval) cannot double-count the same minute. The check
# is done inside the upsert against the row's own updated_at, so it needs no
# cache and holds across app processes.
class CrmTimeLogsController < ApplicationController
  MIN_GAP = 50

  def create
    return head(:no_content) unless CrmTimeLog.available?

    now  = Time.current
    step = CrmTimeLog::PING_SECONDS
    fresh = "updated_at <= VALUES(updated_at) - INTERVAL #{MIN_GAP} SECOND"

    # SET clauses run left to right in MySQL: `seconds` is decided against the
    # OLD updated_at, and updated_at is only moved when a minute was credited.
    CrmTimeLog.upsert(
      { user_id: current_user.id, date: Time.zone.today, seconds: step, created_at: now, updated_at: now },
      on_duplicate: Arel.sql(
        "seconds = IF(#{fresh}, seconds + #{step}, seconds), " \
        "updated_at = IF(#{fresh}, VALUES(updated_at), updated_at)"
      )
    )

    head :no_content
  end
end
