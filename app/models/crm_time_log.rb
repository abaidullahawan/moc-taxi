# Seconds of active CRM time per user per day. Written only by
# CrmTimeLogsController#create, as one upsert per heartbeat.
class CrmTimeLog < ApplicationRecord
  # The heartbeat pings once a minute; one ping never adds more than this.
  PING_SECONDS = 60

  belongs_to :user

  def self.available?
    table_exists?
  rescue ActiveRecord::StatementInvalid
    false
  end
end
