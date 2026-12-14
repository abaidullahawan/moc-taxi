# One day of CRM work per user for one tenant: who did what, who did nothing,
# and what is piling up. Emailed by UserPerformanceJob at the daily report's
# time, to the same Email To / CC / BCC (DigestMailer#performance).
#
# The figures are V2::Analytics::CrmUserPerformancePayload over the whole
# company (CrmTeamVisibility.company_roster, the admin tier's roster) for that
# one day, so a person's row reads the same as /user-performance for that day:
#
#   new leads, calls, visits done   CrmTeamPerformancePayload's KPIs
#   moved to Closed, actions        PaperTrail / created_by, dated by when
#                                   the work happened
#   overdue                         open follow-ups dated before today, now
#
# Reads whatever tenant ActiveRecord is connected to, like DailyDigest.
class UserPerformanceDigest
  Row = Struct.new(:id, :name, :new_leads, :calls, :connected, :visits, :closed, :actions,
                   :follow_ups_due, :follow_ups_done, :overdue, :score, :status, keyword_init: true) do
    def active?
      actions.positive?
    end
  end

  # A company whose CRM saw nothing in this many days gets no email: a shop
  # that tried leads once would otherwise be told "nobody worked" every day.
  IN_USE_DAYS = 30

  delegate :tenant, :date, :company_name, :recipients, :recipients?, to: :@daily

  def initialize(tenant, date = Time.zone.yesterday)
    @daily = DailyDigest.new(tenant, date)
  end

  def roster
    @roster ||= CrmTeamVisibility.company_roster
  end

  # The company's own stage words (CrmStageMap): "Moved to Converted",
  # "Site Visits done", rather than the real-estate defaults.
  def stage_map
    @stage_map ||= CrmStageMap.current
  end

  def sale_word
    stage_map.describe('sale')
  end

  def visits_word
    stage_map.visit_word.pluralize
  end

  # Also false when nobody would be listed: an email of empty tables says
  # nothing the "no CRM work" skip does not.
  def crm_in_use?
    return @crm_in_use if defined?(@crm_in_use)

    @crm_in_use = table?('leads') && roster.any? && begin
      recent = (date - (IN_USE_DAYS - 1)).beginning_of_day..date.end_of_day
      Lead.where(created_at: recent).exists? ||
        FollowUp.where(updated_at: recent).exists? ||
        CallLog.where(called_at: recent).exists?
    end && rows.any?
  rescue ActiveRecord::StatementInvalid => e
    # A tenant that missed a CRM migration gets no performance email, not a
    # failure every morning.
    Rails.logger.warn("[UserPerformanceDigest] #{tenant}: #{e.message}")
    @crm_in_use = false
  end

  def perf
    @perf ||= V2::Analytics::CrmUserPerformancePayload.call(
      user_ids: roster.keys, roster: roster, range: date..date, per_member: true
    )
  end

  # Everyone who worked that day, best first, then the people holding work
  # (open follow-ups, or leads given to them lately) who did nothing. People
  # with neither -- someone who left months ago -- are not listed.
  def rows
    @rows ||= begin
      due = FollowUp.where(assigned_to_id: roster.keys, date: date.all_day).group(:assigned_to_id, :is_complete).count
      scores = month_scores

      all = perf[:members].map do |m|
        x = m[:metrics]
        Row.new(id: m[:id], name: m[:name], new_leads: x[:raw_leads], calls: x[:dialled], connected: x[:connected],
                visits: x[:visit_done], closed: m[:closed_moves], actions: m[:actions], overdue: m[:overdue],
                follow_ups_due: due[[m[:id], false]].to_i + due[[m[:id], true]].to_i,
                follow_ups_done: due[[m[:id], true]].to_i,
                score: scores.dig(m[:id], :score), status: scores.dig(m[:id], :status))
      end
      active, idle = all.partition(&:active?)
      holding = holding_work_ids
      active.sort_by { |r| [-r.closed, -r.visits, -r.connected, -r.actions, r.name] } +
        idle.select { |r| holding.include?(r.id) || r.new_leads.positive? }.sort_by { |r| [-r.overdue, r.name] }
    end
  end

  def active_rows
    rows.select(&:active?)
  end

  def idle_rows
    rows.reject(&:active?)
  end

  # The team's figures for the day, with the previous day's where the
  # payload has them (the KPI cards; stage moves are not kept per day).
  def totals
    @totals ||= begin
      kpis = perf[:kpis]
      fu = perf[:follow_ups]
      {
        new_leads: [kpis[:totals][:raw_leads], kpis[:previous][:raw_leads]],
        calls: [kpis[:totals][:dialled], kpis[:previous][:dialled]],
        connected: [kpis[:totals][:connected], kpis[:previous][:connected]],
        visits: [kpis[:totals][:visit_done], kpis[:previous][:visit_done]],
        closed: [perf[:stage_moves][:closed], nil],
        actions: [perf[:activity][:total], nil],
        follow_ups_due: fu[:due],
        follow_ups_done: fu[:done],
        overdue: fu[:overdue]
      }
    end
  end

  def calls_logged?
    perf[:calls][:ever_logged]
  end

  def targets?
    rows.any?(&:score)
  end

  # Dangerous Zone tiles with something in them: [[title, count], ...]
  def attention
    perf[:icu].filter_map do |bucket, n|
      [V2::Analytics::CrmIcuPayload::BUCKETS.dig(bucket, :title), n] if n.positive?
    end
  end

  # Facts an owner acts on, most useful first.
  def highlights
    @highlights ||= begin
      out = []
      top = active_rows.first
      if top && (top.closed + top.visits + top.connected).positive?
        parts = []
        parts << "#{top.closed} moved to #{sale_word}" if top.closed.positive?
        parts << "#{top.visits} #{stage_map.visit_word.downcase.pluralize(top.visits)} done" if top.visits.positive?
        parts << "#{top.connected} connected #{'call'.pluralize(top.connected)}" if top.connected.positive?
        out << "Best day: #{top.name}, with #{parts.to_sentence}."
      end

      idle = idle_rows
      if idle.any?
        names = idle.first(6).map(&:name)
        names << "#{idle.size - 6} more" if idle.size > 6
        out << "No CRM work from #{names.to_sentence}, though #{idle.one? ? 'they hold' : 'each holds'} open follow-ups or new leads."
      end

      t = totals
      if t[:follow_ups_due].positive?
        out << "#{delimit(t[:follow_ups_done])} of the #{delimit(t[:follow_ups_due])} follow-ups due were completed " \
               "(#{(t[:follow_ups_done] * 100.0 / t[:follow_ups_due]).round}%)."
      end

      worst = rows.max_by(&:overdue)
      if worst&.overdue&.positive?
        out << "#{delimit(t[:overdue])} follow-ups are overdue; #{worst.name} holds the most (#{delimit(worst.overdue)})."
      end

      untouched = perf[:speed][:untouched]
      out << "#{delimit(untouched)} of the day's #{delimit(perf[:speed][:total])} new leads have not been touched yet." if untouched.positive?
      out << 'No calls are logged in the CRM, so the call columns read 0.' unless calls_logged?
      out
    end
  end

  private

  # Month-to-date target score per person (the Team tab's), when anyone in
  # the company has a target this month. A one-day score against a monthly
  # target would only say whether today happened to be busy.
  def month_scores
    return {} unless CrmTarget.available? && CrmTarget.where(month: date.beginning_of_month).exists?

    V2::Analytics::CrmTeamPerformancePayload.call(roster: roster, range: date.beginning_of_month..date, team_targets: false)[:members]
                                            .to_h { |m| [m[:id], m.slice(:score, :status)] }
  end

  def holding_work_ids
    since = (date - (IN_USE_DAYS - 1)).beginning_of_day
    FollowUp.where(assigned_to_id: roster.keys, is_complete: false).where('follow_ups.date >= ?', since)
            .distinct.pluck(:assigned_to_id) |
      Lead.where(assigned_to_id: roster.keys, created_at: since..date.end_of_day).distinct.pluck(:assigned_to_id)
  end

  def delimit(number)
    number.to_fs(:delimited)
  end

  def table?(name)
    ActiveRecord::Base.connection.data_source_exists?(name)
  end
end
