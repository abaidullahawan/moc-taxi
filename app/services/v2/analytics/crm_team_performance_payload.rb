# frozen_string_literal: true

module V2
  module Analytics
    # Figures for the CRM Summary's Team Performance tab (/crm-summary/team).
    #
    # Every KPI is attributed to a person, from the column that already records
    # who did the work:
    #
    #   raw / dead / furnished / token / sale   leads.assigned_to_id
    #   dialled / connected / qualified calls   call_logs.user_id (the agent)
    #   visit set / visit done                  follow_ups.assigned_to_id
    #   CRM time                                crm_time_logs.user_id
    #
    # The lead KPIs are a COHORT: the leads created in the range, and what stage
    # they are in now. There is no "marked dead on" or "closed on" date to count
    # by — a stage change only exists as YAML text in PaperTrail — so "Sale" here
    # means "leads taken in this period that have closed", not "deals closed in
    # this period". The ratios on the page are cohort ratios for the same reason,
    # which is what keeps Lead -> Sale and Lead -> Dead comparable.
    #
    # Call KPIs read OUTGOING call_logs only. Connected = any duration;
    # Qualified = at least QUALIFIED_CALL_SECONDS.
    class CrmTeamPerformancePayload
      QUALIFIED_CALL_SECONDS = 60

      # Which of the company's own deal statuses are the sale, token, dead,
      # visit and new stages, and which task types are visits, comes from
      # CrmStageMap (the company's saved mapping, else the usual titles).

      COUNT_KPIS = %i[raw_leads dead_leads furnished_leads dialled connected
                      qualified_calls visit_set visit_done token sale].freeze

      # Past this many days the trend is drawn per month; a daily line over a
      # year is 365 points of noise.
      DAILY_TREND_MAX_DAYS = 62

      def self.call(**kwargs)
        new(**kwargs).call
      end

      # roster          { user_id => name } — the people this viewer may see,
      #                 already narrowed to one person when a member is picked.
      # range           Date..Date
      # team_targets    true when tenant-wide (user_id NULL) targets apply to
      #                 this view; false for a manager's own team or a single
      #                 member, whose team target is the sum of their members'.
      def initialize(roster:, range:, team_targets:, stage_map: nil)
        @roster       = roster
        @ids          = roster.keys
        @range        = range
        @team_targets = team_targets
        @stage_map    = stage_map
      end

      def stage_map
        @stage_map ||= CrmStageMap.current
      end

      def call
        current  = metrics_by_member(@range)
        previous = metrics_by_member(previous_range)
        targets  = member_targets

        members = @roster.map do |id, name|
          m = current[id]
          t = targets[id] || {}
          score = score_for(m, t)
          { id: id, name: name, metrics: m, targets: t, score: score, status: status_for(score) }
        end

        totals = team_totals(current)
        team_target = team_target_for(targets)

        {
          range: @range,
          previous_range: previous_range,
          days: days,
          elapsed_days: elapsed_days,
          totals: totals,
          previous: team_totals(previous),
          targets: team_target,
          pace: pace_share,
          members: members.sort_by { |r| [-(r[:score] || -1), -r[:metrics][:sale], -r[:metrics][:raw_leads]] },
          trend: trend,
          outcome: outcome,
          insights: insights(members, totals, team_totals(previous), team_target),
          time_tracking: CrmTimeLog.available?,
          targets_available: CrmTarget.available?,
          calls_logged: @ids.any? && CallLog.where(user_id: @ids).exists?
        }
      end

      # Which column attributes each KPI's rows to a person.
      PERSON_COLUMN = {
        raw_leads: 'leads.assigned_to_id', dead_leads: 'leads.assigned_to_id',
        furnished_leads: 'leads.assigned_to_id', token: 'leads.assigned_to_id',
        sale: 'leads.assigned_to_id',
        dialled: 'call_logs.user_id', connected: 'call_logs.user_id',
        qualified_calls: 'call_logs.user_id',
        visit_set: 'follow_ups.assigned_to_id', visit_done: 'follow_ups.assigned_to_id',
        crm_minutes: 'crm_time_logs.user_id'
      }.freeze

      # The rows behind one KPI, for this roster and range (default: the
      # payload's own range).
      #
      # This is the ONLY definition of each KPI. The counts on the page are
      # this relation grouped by PERSON_COLUMN, and the drill-down behind each
      # card (CrmSummaryController#team_records) lists this same relation, so
      # the figure on a card and the rows it opens cannot disagree.
      def scope(kpi, r = @range)
        t = time_range(r)
        cohort = Lead.where(assigned_to_id: @ids, created_at: t)
        calls  = CallLog.where(user_id: @ids, called_at: t, call_type: CallLog.call_types[:OUTGOING])

        case kpi.to_sym
        when :raw_leads  then cohort
        when :dead_leads then cohort.where(lead_status_id: stage_ids('dead'))
        when :token      then cohort.where(lead_status_id: stage_ids('token'))
        when :sale       then cohort.where(lead_status_id: stage_ids('sale'))
        # Furnished = has at least one follow-up on it (the "leads with tasks"
        # of the reference). EXISTS rather than a join so a lead with ten
        # follow-ups still counts once.
        when :furnished_leads
          cohort.where(<<~SQL.squish)
            EXISTS (SELECT 1 FROM follow_ups f
                    WHERE f.followable_type = 'Lead' AND f.followable_id = leads.id
                      AND f.deleted_at IS NULL)
          SQL
        when :dialled         then calls
        when :connected       then calls.where('call_logs.duration > 0')
        when :qualified_calls then calls.where('call_logs.duration >= ?', QUALIFIED_CALL_SECONDS)
        when :visit_set       then visit_follow_ups.where(created_at: t)
        when :visit_done      then visit_follow_ups.where(is_complete: true, date: t)
        when :crm_minutes     then CrmTimeLog.where(user_id: @ids, date: r)
        else raise ArgumentError, "unknown KPI #{kpi}"
        end
      end

      private

      def days
        (@range.last - @range.first).to_i + 1
      end

      # Days of the range that have happened. A range running into the future
      # (the default, month-to-date) must not average CRM time over days nobody
      # could have worked yet.
      def elapsed_days
        last = [@range.last, Time.zone.today].min
        [(last - @range.first).to_i + 1, 0].max
      end

      # Share of the range already elapsed — how far along a target the team
      # should be by now.
      def pace_share
        days.positive? ? (elapsed_days.to_f / days).clamp(0, 1) : 0
      end

      def previous_range
        prev_last = @range.first - 1
        (prev_last - (days - 1))..prev_last
      end

      def time_range(r)
        r.first.beginning_of_day..r.last.end_of_day
      end

      # --- metrics ------------------------------------------------------------

      def metrics_by_member(r)
        base = @ids.index_with { COUNT_KPIS.index_with { 0 }.merge(crm_minutes: 0) }
        return base if @ids.empty?

        COUNT_KPIS.each do |kpi|
          scope(kpi, r).group(PERSON_COLUMN[kpi]).count.each do |uid, n|
            base[uid][kpi] += n if base[uid]
          end
        end

        if CrmTimeLog.available?
          d = [elapsed_days_for(r), 1].max
          scope(:crm_minutes, r).group(PERSON_COLUMN[:crm_minutes]).sum(:seconds).each do |uid, secs|
            base[uid][:crm_minutes] = (secs.to_f / 60 / d).round if base[uid]
          end
        end

        base
      end

      # Status ids playing `role`. [0] rather than [] when none do, so the
      # scope reads "no rows" instead of dropping the condition.
      def stage_ids(role)
        stage_map.stage_ids(role).presence || [0]
      end

      def elapsed_days_for(r)
        last = [r.last, Time.zone.today].min
        [(last - r.first).to_i + 1, 0].max
      end

      # Follow-ups whose task type is one of the company's visit task types.
      # Until the company maps them, the older free-text follow_ups.task_type
      # column is matched on "visit" as well, as it always was.
      def visit_follow_ups
        ids = stage_map.visit_task_ids.presence || [0]
        rel = FollowUp.where(assigned_to_id: @ids)
        if stage_map.match_free_text_visits?
          rel.where('follow_ups.task_type_id IN (?) OR LOWER(follow_ups.task_type) LIKE ?', ids, '%visit%')
        else
          rel.where(task_type_id: ids)
        end
      end

      # Counts sum across the team. CRM time is a per-person daily average, so
      # the team figure is the average of its members, not their sum.
      def team_totals(by_member)
        totals = COUNT_KPIS.index_with { |k| by_member.values.sum { |m| m[k] } }
        totals[:crm_minutes] = @ids.any? ? (by_member.values.sum { |m| m[:crm_minutes] }.to_f / @ids.size).round : 0
        totals
      end

      # --- targets ------------------------------------------------------------

      # { user_id_or_nil => { kpi_sym => target for this range } }
      def target_rows
        @target_rows ||= begin
          return {} unless CrmTarget.available?

          months = (@range.first.beginning_of_month..@range.last).select { |d| d.day == 1 }
          rows = CrmTarget.where(month: months, user_id: @ids + [nil])
          out = Hash.new { |h, k| h[k] = {} }

          rows.group_by { |r| [r.user_id, r.kpi] }.each do |(uid, kpi), list|
            meta = CrmTarget::KPIS[kpi]
            next unless meta

            # A monthly count is prorated by how much of that month the range
            # covers; a daily figure (CRM minutes) is averaged over the same
            # overlap instead, since it does not accumulate.
            weighted = list.map { |r| [r.value.to_f, overlap_days(r.month), r.month.end_of_month.day] }
            value =
              if meta[:daily]
                span = weighted.sum { |_, d, _| d }
                span.positive? ? weighted.sum { |v, d, _| v * d } / span : 0
              else
                weighted.sum { |v, d, len| v * d / len }
              end
            out[uid][kpi.to_sym] = value.round(1)
          end
          out
        end
      end

      def overlap_days(month)
        first = [month, @range.first].max
        last  = [month.end_of_month, @range.last].min
        [(last - first).to_i + 1, 0].max
      end

      def member_targets
        target_rows.except(nil)
      end

      def team_target_for(member_targets)
        CrmTarget::KPIS.each_with_object({}) do |(kpi, meta), out|
          k = kpi.to_sym
          explicit = @team_targets ? target_rows.dig(nil, k) : nil
          set = member_targets.values.filter_map { |t| t[k] }

          out[k] =
            if explicit
              explicit
            elsif set.any?
              meta[:daily] ? (set.sum / set.size).round(1) : set.sum
            end
        end
      end

      # Score: mean achievement across the KPIs that have a target, each capped
      # at 100% so one runaway figure cannot hide three missed ones. Measured
      # against PACE (the share of the target due by today) rather than the
      # whole target, or everyone would read "at risk" on the 2nd of the month.
      def score_for(metrics, targets)
        parts = targets.filter_map do |kpi, target|
          next unless target.to_f.positive?

          due = CrmTarget::KPIS[kpi.to_s][:daily] ? target.to_f : target.to_f * pace_share
          next unless due.positive?

          [metrics[kpi].to_f / due, 1.0].min
        end
        return nil if parts.empty?

        ((parts.sum / parts.size) * 100).round
      end

      def status_for(score)
        return :none if score.nil?
        return :on_track if score >= 90
        return :behind if score >= 60

        :at_risk
      end

      # --- trend --------------------------------------------------------------

      def trend
        return { labels: [], series: {} } if @ids.empty?

        daily = days <= DAILY_TREND_MAX_DAYS
        fmt   = daily ? '%Y-%m-%d' : '%Y-%m'
        keys  =
          if daily
            @range.to_a
          else
            (@range.first.beginning_of_month..@range.last).select { |d| d.day == 1 }
          end
        # Same scopes as the cards, bucketed by the column each is dated by.
        dated_by = {
          raw_leads: 'leads.created_at', dialled: 'call_logs.called_at',
          visit_set: 'follow_ups.created_at', sale: 'leads.created_at'
        }
        series = dated_by.to_h do |kpi, col|
          counts = scope(kpi).group(Arel.sql("DATE_FORMAT(#{col}, '#{fmt}')")).count
          [kpi, keys.map { |d| counts[d.strftime(fmt)].to_i }]
        end

        labels = keys.map { |d| daily ? d.strftime('%-d %b') : d.strftime('%b %Y') }
        { labels: labels, series: series, grain: daily ? :day : :month }
      end

      # --- outcome ------------------------------------------------------------

      OUTCOMES = [
        [:converted,     'Converted to sale'],
        [:visited,       'Visited (no sale)'],
        [:in_progress,   'In progress'],
        [:dead,          'Dead / lost'],
        [:not_contacted, 'Not contacted']
      ].freeze

      def outcome
        counts = OUTCOMES.to_h { |k, _| [k, 0] }
        unless @ids.empty?
          Lead.where(assigned_to_id: @ids, created_at: time_range(@range))
              .group(:lead_status_id).count.each do |sid, n|
            role = sid && stage_map.role_of(sid)
            key =
              case role
              when 'sale', 'token' then :converted
              when 'visit' then :visited
              when 'dead' then :dead
              when 'new' then :not_contacted
              else sid.nil? ? :not_contacted : :in_progress
              end
            counts[key] += n
          end
        end

        total = counts.values.sum
        rows = OUTCOMES.map do |key, label|
          n = counts[key]
          { key: key, label: label, count: n, share: total.positive? ? ((n.to_f / total) * 100).round(1) : 0 }
        end
        { total: total, rows: rows }
      end

      # --- insights -----------------------------------------------------------

      # Statements of fact from the figures above, most actionable first.
      def insights(members, totals, previous, team_target)
        out = []

        if members.empty?
          out << 'No team members are visible for this filter.'
          return out
        end

        scored = members.select { |m| m[:score] }
        if scored.any?
          top = scored.max_by { |m| m[:score] }
          out << "#{top[:name]} leads the team at #{top[:score]}% of target pace."
          at_risk = scored.count { |m| m[:status] == :at_risk }
          out << "#{at_risk} of #{scored.size} members with targets are under 60% of pace." if at_risk.positive?
        else
          best = members.max_by { |m| [m[:metrics][:sale], m[:metrics][:visit_done], m[:metrics][:raw_leads]] }
          if best && (best[:metrics][:sale] + best[:metrics][:visit_done]).positive?
            out << "#{best[:name]} has the most closed business: #{best[:metrics][:sale]} sale(s), #{best[:metrics][:visit_done]} #{stage_map.visit_word.downcase}(s) done."
          end
        end

        # The KPI furthest behind the pace its target implies.
        behind = team_target.filter_map do |kpi, target|
          next unless target.to_f.positive?

          due = CrmTarget::KPIS[kpi.to_s][:daily] ? target.to_f : target.to_f * pace_share
          next unless due.positive?

          [kpi, (totals[kpi].to_f / due * 100).round]
        end.min_by { |_, pct| pct }
        if behind && behind[1] < 100
          out << "#{CrmTarget::KPIS[behind[0].to_s][:label]} is at #{behind[1]}% of where the target says it should be by today."
        end

        idle = members.count do |m|
          x = m[:metrics]
          (x[:dialled] + x[:visit_set] + x[:visit_done] + x[:crm_minutes]).zero?
        end
        out << "#{idle} of #{members.size} members logged no calls, #{stage_map.visit_word.downcase.pluralize} or CRM time in this range." if idle.positive?

        if previous[:raw_leads].positive?
          change = ((totals[:raw_leads] - previous[:raw_leads]).to_f / previous[:raw_leads] * 100).round
          word = change.negative? ? 'down' : 'up'
          out << "Raw leads are #{word} #{change.abs}% on the previous #{days} days." unless change.zero?
        end

        if totals[:raw_leads].positive?
          dead = (totals[:dead_leads].to_f / totals[:raw_leads] * 100).round
          out << "#{dead}% of this period's leads are already marked #{stage_map.describe('dead')}." if dead >= 10 && stage_map.uses?(:dead_leads)
        end

        out << 'No outgoing calls are logged for this range, so the call KPIs read 0.' if totals[:dialled].zero?

        out.first(6)
      end
    end
  end
end
