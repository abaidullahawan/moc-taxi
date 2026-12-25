# frozen_string_literal: true

# Who on the team took and made WhatsApp calls: Settings → WhatsApp's
# "Calls" section. Counts the company's calls (WhatsappCall, central
# database) over the last DAYS days, per agent: the one who placed an
# outgoing call (started_by_user_id), or answered an incoming one in the CRM
# (answered_by_user_id).
#
#   report = WhatsappCallActivity.for('production_ews', numbers: numbers)
#   report.rows    # => [Row(user_id: 7, name: 'Ali', outgoing: 12, connected: 9,
#                  #         incoming: 4, talk: 1840, last_at: Time), ...]
#   report.totals  # => { calls:, incoming:, outgoing:, missed:, on_phone:, talk:, recorded: }
#   report.recent  # => the last RECENT calls (WhatsappCall), newest first
#
# Incoming calls nobody took in the CRM have no agent: they are counted as
# missed, or answered on the phone (WhatsappCall#answered_on_phone?), in the
# totals only. Busiest first.
class WhatsappCallActivity
  DAYS = 30
  RECENT = 15

  Row = Struct.new(:user_id, :name, :outgoing, :connected, :incoming, :talk, :last_at, keyword_init: true) do
    def calls
      outgoing + incoming
    end

    # Of the calls they placed, how many the customer picked up.
    def connect_rate
      outgoing.positive? ? (100.0 * connected / outgoing).round : nil
    end
  end

  Report = Struct.new(:rows, :totals, :recent, :names, keyword_init: true)

  def self.for(company, now: Time.current)
    scope = WhatsappCall.where(company: company.to_s, created_at: (now - DAYS.days)..)
    calls = scope.where.not(status: WhatsappCall::OPEN)
                 .pluck(:direction, :status, :started_by_user_id, :answered_by_user_id, :duration, :error, :created_at)
    recent = scope.order(created_at: :desc).limit(RECENT).to_a
    ids = (calls.flat_map { |c| [c[2], c[3]] } + recent.flat_map { |c| [c.started_by_user_id, c.answered_by_user_id] }).compact.uniq
    names = User.where(id: ids).pluck(:id, :name, :email)
                .to_h { |id, name, email| [id, name.presence || email.to_s.split('@').first] }

    per = Hash.new { |h, id| h[id] = Row.new(user_id: id, name: names[id] || 'Removed user', outgoing: 0, connected: 0, incoming: 0, talk: 0) }
    totals = { calls: calls.size, incoming: 0, outgoing: 0, missed: 0, on_phone: 0, talk: 0,
               recorded: (scope.where.not(recording_format: nil).count if WhatsappCall.column_names.include?('recording_format')) }

    calls.each do |direction, status, started_by, answered_by, duration, error, at|
      talk = status == 'ended' ? duration.to_i : 0
      totals[:talk] += talk
      if direction == 'outbound'
        totals[:outgoing] += 1
        next unless started_by

        row = per[started_by]
        row.outgoing += 1
        row.connected += 1 if status == 'ended'
      else
        totals[:incoming] += 1
        if answered_by && status == 'ended'
          row = per[answered_by]
          row.incoming += 1
        else
          totals[status == 'ended' && error == WhatsappCall::ANSWERED_ON_PHONE ? :on_phone : :missed] += 1
          next
        end
      end
      row.talk += talk
      row.last_at = [row.last_at, at].compact.max
    end

    Report.new(rows: per.values.sort_by { |r| [-r.calls, -r.talk, r.name.to_s] }, totals: totals, recent: recent, names: names)
  end

  # 1840 → "30m 40s"; 4000 → "1h 6m".
  def self.talk_time(seconds)
    seconds = seconds.to_i
    return '0m' if seconds.zero?
    return "#{seconds}s" if seconds < 60

    h, rest = seconds.divmod(3600)
    m, s = rest.divmod(60)
    h.positive? ? "#{h}h #{m}m" : "#{m}m #{s}s"
  end
end
