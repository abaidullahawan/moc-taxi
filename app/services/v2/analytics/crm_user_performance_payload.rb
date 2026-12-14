# frozen_string_literal: true

module V2
  module Analytics
    # CRM performance for one person or a hand-picked group (/user-performance).
    #
    # The headline KPIs, targets, score, funnel and trend are NOT recomputed
    # here: they come from CrmTeamPerformancePayload with the roster narrowed to
    # the selection, so this page, the Team Performance tab and the drill-downs
    # behind its cards cannot disagree. The same payload over the viewer's whole
    # roster gives the peer comparison and the ranks.
    #
    # Everything else is about the selection only, and is attributed by the
    # column that records who did the work:
    #
    #   pipeline now, follow-up discipline    leads / follow_ups .assigned_to_id
    #   lead edits, stage moves, follow-up    versions.whodunnit (PaperTrail)
    #     updates
    #   follow-ups scheduled, notes written   follow_ups / notes .created_by
    #   calls                                 call_logs.user_id
    #
    # Stage moves are dated by when they happened, unlike the cohort KPIs, so
    # "Moved to Closed" is the deals closed in the period — the figure the
    # cohort "Sale" card cannot give (see CrmTeamPerformancePayload).
    #
    # With several people selected, counts are the group's combined figures;
    # the peer comparison is per person (the group's average against the
    # team's), so a group of five is not "5× the team average".
    class CrmUserPerformancePayload
      Team = CrmTeamPerformancePayload

      # Compared against the team. Dead leads are left out: fewer is better, so
      # it would pull the index the wrong way.
      PEER_KPIS = {
        raw_leads: 'Raw leads', furnished_leads: 'Furnished', dialled: 'Dialled',
        connected: 'Connected', qualified_calls: 'Qualified calls', visit_set: 'Visit set',
        visit_done: 'Visit done', token: 'Token', sale: 'Sale'
      }.freeze

      ACTIVITY_KINDS = {
        stage_moves:       'Stage moves',
        lead_edits:        'Lead edits',
        follow_ups_set:    'Follow-ups scheduled',
        follow_up_updates: 'Follow-up updates',
        notes:             'Notes written',
        calls:             'Calls'
      }.freeze

      # First touch on a newly assigned lead, in hours.
      SPEED_BUCKETS = [
        [:hour,  'Within 1 hour',  1],
        [:day,   '1 – 24 hours',   24],
        [:days3, '1 – 3 days',     72],
        [:later, 'Over 3 days',    nil]
      ].freeze

      # Speed to lead looks at no more than this many of the period's leads
      # (newest first), to keep its IN lists bounded on a year-long range.
      SPEED_SAMPLE = 3000

      TIMELINE_SIZE = 14

      def self.call(**kwargs)
        new(**kwargs).call
      end

      # user_ids  the selection — one person or several, all in the roster
      # roster    { user_id => name } — everyone the viewer may see; the peer
      #           group
      # range     Date..Date
      # per_member  the per-person rows (:members) even for one person; the
      #           daily user performance email (UserPerformanceDigest) needs
      #           them whatever the company's size
      def initialize(user_ids:, roster:, range:, per_member: false)
        @uids   = user_ids.uniq
        @roster = roster
        @range  = range
        @per_member = per_member
      end

      def group?
        @uids.size > 1
      end

      def call
        mine = Team.call(roster: @roster.slice(*@uids), range: @range, team_targets: false, stage_map: stage_map)
        team = @roster.size > @uids.size ? Team.call(roster: @roster, range: @range, team_targets: false, stage_map: stage_map) : mine
        peer_rows = peers(team[:members])

        activity = activity_payload
        result = {
          group: group?,
          kpis: mine,
          me: selection_score(team[:members]),
          rank: rank(team[:members]),
          peers: peer_rows,
          peer_index: peer_index(peer_rows),
          stage_peers: stage_peers(team[:members]),
          activity: activity,
          stage_moves: activity[:stage_moves],
          speed: speed_to_lead,
          pipeline: pipeline,
          follow_ups: follow_up_discipline,
          calls: calls,
          sources: sources,
          icu: V2::Analytics::CrmIcuPayload.new(user_ids: @uids).counts,
          timeline: timeline(activity[:lead_versions])
        }
        result[:members] = member_rows(team[:members], activity) if group? || @per_member
        result[:insights] = insights(result)
        result
      end

      private

      def today
        @today ||= Time.zone.today
      end

      def time_range
        @range.first.beginning_of_day..@range.last.end_of_day
      end

      # The part of the range that has happened.
      def elapsed_range
        last = [@range.last, today].min
        @range.first.beginning_of_day..last.end_of_day
      end

      def stage_titles
        @stage_titles ||= LeadStatus.with_deleted.pluck(:id, :title).to_h
      end

      # The company's own stage roles (CrmStageMap): which of its statuses are
      # the sale, token, dead... stages. Shared with the Team payload so both
      # read one mapping.
      def stage_map
        @stage_map ||= CrmStageMap.current
      end

      # Status ids playing any of `roles`; [0] when none, so IN () still reads
      # "no rows".
      def role_ids(*roles)
        roles.flat_map { |r| stage_map.stage_ids(r) }.uniq.presence || [0]
      end

      def stage_role(id)
        id && stage_map.role_of(id)
      end

      def stage_tone(id)
        case stage_role(id)
        when 'sale', 'token' then :success
        when 'dead' then :danger
        end
      end

      # Stages a lead is finished in: won, deposited or lost.
      def closed_stage_ids
        @closed_stage_ids ||= role_ids('sale', 'token', 'dead')
      end

      # PEER_KPIS minus the ones this company does not use, named in its words.
      def peer_kpis
        @peer_kpis ||= PEER_KPIS.select { |k, _| stage_map.uses?(k) }.to_h do |k, label|
          [k, case k
              when :token then stage_map.token_word
              when :visit_set then "#{stage_map.visit_word} set"
              when :visit_done then "#{stage_map.visit_word} done"
              else label
              end]
        end
      end

      # whodunnit is a string column.
      def my_versions
        PaperTrail::Version.where(whodunnit: @uids.map(&:to_s))
      end

      def first_name(id)
        @roster[id].to_s.split.first.presence || "User ##{id}"
      end

      # --- rank, score & peers ------------------------------------------------

      def selected(members)
        members.select { |m| @uids.include?(m[:id]) }
      end

      # Position in the Team tab's own ranking (score, then sales, then leads),
      # so "#3" here is the row it sits on there. For a group: each member's
      # position, best first.
      def rank(members)
        positions = members.each_with_index.filter_map { |m, i| [m[:id], i + 1] if @uids.include?(m[:id]) }.to_h
        {
          position: positions.values.min,
          positions: positions,
          of: members.size,
          basis: members.any? { |m| m[:score] } ? 'by target score' : 'by sales, then leads'
        }
      end

      # One person's target score, or the group's mean over the members who
      # have targets.
      def selection_score(members)
        rows = selected(members)
        return rows.first if rows.size == 1

        scores = rows.filter_map { |m| m[:score] }
        score = scores.any? ? (scores.sum.to_f / scores.size).round : nil
        status =
          if score.nil? then :none
          elsif score >= 90 then :on_track
          elsif score >= 60 then :behind
          else :at_risk
          end
        { id: nil, score: score, status: status }
      end

      # The share of the OTHER members whose figure is below this one (a tie
      # counts half). nil when nobody on the team has any of it.
      def percentile(values, mine)
        return nil if values.size < 2 || values.max.to_f <= 0

        below = values.count { |v| v < mine }
        ties  = values.count { |v| v == mine } - 1
        (((below + ties * 0.5) / (values.size - 1)) * 100).round
      end

      # Each KPI against the visible team, per person: the selection's average
      # (one person's own figure), the team average and best, and the mean of
      # the selected members' percentiles.
      def peers(members)
        sel = selected(members)
        n = members.size
        peer_kpis.map do |key, label|
          values = members.map { |m| m[:metrics][key].to_f }
          mine = sel.any? ? sel.sum { |m| m[:metrics][key].to_f } / sel.size : 0.0
          pcts = sel.filter_map { |m| percentile(values, m[:metrics][key].to_f) }
          {
            key: key, label: label, mine: mine.round(1),
            total: sel.sum { |m| m[:metrics][key].to_f },
            avg: n.positive? ? (values.sum / n).round(1) : 0,
            best: values.max.to_f,
            percentile: pcts.any? ? (pcts.sum.to_f / pcts.size).round : nil
          }
        end
      end

      # "Compared with the team", one row per deal status THIS company has (in
      # its own order): of the leads taken in the period, how many sit in that
      # status now — the selection's (per person) against the team's average
      # and best. Same cohort as the KPI cards.
      #
      # Whether more is better depends on what the status means, which only
      # the stage mapping knows: sale / token / visit are good, dead is bad
      # (its percentile is turned round), anything else is neutral and gets
      # no verdict. The performance index stays on the KPIs (#peers): a
      # percentile of "Power Off" leads says nothing about performance.
      def stage_peers(members)
        ids = members.map { |m| m[:id] }
        return [] if ids.empty?

        counts = Lead.where(assigned_to_id: ids, created_at: time_range)
                     .group(:assigned_to_id, :lead_status_id).count
        sel = selected(members).map { |m| m[:id] }
        n = ids.size

        stage_map.statuses.map do |sid, title|
          values = ids.map { |uid| counts[[uid, sid]].to_f }
          mine_values = sel.map { |uid| counts[[uid, sid]].to_f }
          role = stage_map.role_of(sid)
          tone = case role
                 when 'sale', 'token', 'visit' then :good
                 when 'dead' then :bad
                 else :neutral
                 end
          pcts = tone == :neutral ? [] : sel.filter_map { |uid| percentile(values, counts[[uid, sid]].to_f) }
          pct = pcts.any? ? (pcts.sum.to_f / pcts.size).round : nil
          pct = 100 - pct if pct && tone == :bad
          {
            id: sid, label: title.to_s.strip.titleize, role: role, tone: tone,
            mine: mine_values.any? ? (mine_values.sum / mine_values.size).round(1) : 0.0,
            total: mine_values.sum,
            avg: n.positive? ? (values.sum / n).round(1) : 0,
            best: values.max.to_f,
            team_total: values.sum,
            percentile: pct
          }
        end
      end

      # Mean percentile over the KPIs the team has any of. nil when there is
      # nobody to compare with.
      def peer_index(rows)
        pcts = rows.filter_map { |r| r[:percentile] }
        return nil if pcts.empty?

        (pcts.sum.to_f / pcts.size).round
      end

      # Group view: one row per selected person, so the combined figures above
      # can be read back to who produced them.
      def member_rows(members, activity)
        overdue = FollowUp.where(assigned_to_id: @uids, is_complete: false)
                          .where('follow_ups.date < ?', today.beginning_of_day)
                          .group(:assigned_to_id).count
        positions = rank(members)[:positions]
        all_values = peer_kpis.keys.index_with { |k| members.map { |m| m[:metrics][k].to_f } }

        selected(members).map do |m|
          pcts = peer_kpis.keys.filter_map { |k| percentile(all_values[k], m[:metrics][k].to_f) }
          {
            id: m[:id], name: m[:name], metrics: m[:metrics], score: m[:score], status: m[:status],
            rank: positions[m[:id]], peer_index: pcts.any? ? (pcts.sum.to_f / pcts.size).round : nil,
            actions: activity[:by_member][m[:id]].to_i,
            closed_moves: activity[:closed_by_member][m[:id]].to_i,
            overdue: overdue[m[:id]].to_i
          }
        end.sort_by { |r| [r[:rank] || 9999] }
      end

      # --- activity -----------------------------------------------------------

      # Everything the selection did in the range, one count per kind per day,
      # plus the stage moves and lead edits the timeline lists.
      #
      # One read of versions: whodunnit has no index, so the scan is bounded by
      # item_type (indexed) and the range rather than repeated per section.
      # Only the head of object_changes is fetched for a stage move — enough to
      # read the from/to ids without hauling every lead's YAML.
      def activity_payload
        days = Hash.new { |h, d| h[d] = Hash.new(0) }
        by_member = Hash.new(0)
        closed_by_member = Hash.new(0)
        sale_ids = role_ids('sale')

        rows = my_versions.where(item_type: %w[Lead FollowUp], event: 'update', created_at: time_range)
                          .order(created_at: :desc)
                          .pluck(:whodunnit, :item_type, :item_id, :created_at,
                                 Arel.sql("IF(object_changes LIKE '%lead_status_id:%', " \
                                          "SUBSTRING(object_changes, LOCATE('lead_status_id:', object_changes), 48), NULL)"))

        moves = Hash.new(0)
        lead_versions = []
        rows.each do |who, type, item_id, at, head|
          uid = who.to_i
          date = at.to_date
          by_member[uid] += 1
          if type == 'FollowUp'
            days[date][:follow_up_updates] += 1
            next
          end

          to_id = head && head[/\Alead_status_id:\s*\n-[^\n]*\n-\s*(\d+)/, 1]&.to_i
          if to_id
            days[date][:stage_moves] += 1
            moves[to_id] += 1
            closed_by_member[uid] += 1 if sale_ids.include?(to_id)
          else
            days[date][:lead_edits] += 1
          end
          lead_versions << { user_id: uid, lead_id: item_id, at: at, to: to_id } if lead_versions.size < TIMELINE_SIZE
        end

        {
          follow_ups_set: [FollowUp, :created_by, :created_at],
          notes:          [Note, :created_by, :created_at],
          calls:          [CallLog, :user_id, :called_at]
        }.each do |kind, (model, who_col, at_col)|
          table = model.table_name
          model.where(who_col => @uids, at_col => time_range)
               .group(Arel.sql("DATE(#{table}.#{at_col})"), who_col).count
               .each do |(d, uid), n|
                 days[d.to_date][kind] += n
                 by_member[uid] += n
               end
        end

        totals = ACTIVITY_KINDS.keys.index_with { |k| days.values.sum { |h| h[k] } }
        series = @range.map { |d| { date: d, count: days[d].values.sum, kinds: days[d].dup, future: d > today } }
        past   = series.reject { |s| s[:future] }
        active = past.count { |s| s[:count].positive? }

        {
          totals: totals,
          total: totals.values.sum,
          days: series,
          levels: activity_levels(past.map { |s| s[:count] }),
          active_days: active,
          elapsed_days: past.size,
          streak: longest_streak(past),
          busiest_day: past.max_by { |s| s[:count] }&.then { |s| s[:count].positive? ? s : nil },
          weekdays: weekday_mix(past),
          stage_moves: stage_move_rows(moves),
          lead_versions: lead_versions,
          by_member: by_member,
          closed_by_member: closed_by_member
        }
      end

      # Cut points for the calendar's four shades: quartiles of the active
      # days, so one very busy day does not wash every other day out.
      def activity_levels(counts)
        active = counts.select(&:positive?).sort
        return [1, 2, 3] if active.empty?

        q = ->(p) { active[((active.size - 1) * p).round] }
        [q.call(0.25), q.call(0.5), q.call(0.75)]
      end

      def longest_streak(series)
        best = run = 0
        series.each do |s|
          run = s[:count].positive? ? run + 1 : 0
          best = run if run > best
        end
        best
      end

      # Average activity per weekday (Mon first), over the days that happened.
      def weekday_mix(series)
        by = series.group_by { |s| s[:date].cwday }
        (1..7).map do |wd|
          list = by[wd] || []
          total = list.sum { |s| s[:count] }
          { label: Date::ABBR_DAYNAMES[wd % 7], total: total, avg: list.any? ? (total.to_f / list.size).round(1) : 0 }
        end
      end

      def stage_move_rows(moves)
        total = moves.values.sum
        positions = LeadStatus.with_deleted.pluck(:id, :position).to_h
        rows = moves.map do |id, n|
          tone = stage_tone(id)
          { id: id, title: stage_titles[id].presence || 'Unknown stage', count: n, tone: tone,
            share: total.positive? ? (n * 100.0 / total).round(1) : 0 }
        end
        { total: total,
          closed: rows.select { |r| stage_role(r[:id]) == 'sale' }.sum { |r| r[:count] },
          dead: rows.select { |r| stage_role(r[:id]) == 'dead' }.sum { |r| r[:count] },
          rows: rows.sort_by { |r| [positions[r[:id]] || 999, -r[:count]] } }
      end

      # --- speed to lead ------------------------------------------------------

      # How long after a lead reached its holder they first did something on
      # it: edited it, scheduled a follow-up, wrote a note or called. Only the
      # holder's own actions count, so in a group one agent touching another's
      # lead does not make it look picked up. The clock starts at assigned_at
      # (when present) — a lead created last month and handed over today has
      # not been waiting a month.
      def speed_to_lead
        leads = Lead.where(assigned_to_id: @uids, created_at: time_range)
                    .order(created_at: :desc).limit(SPEED_SAMPLE)
                    .pluck(:id, :created_at, :assigned_at, :assigned_to_id)
        empty = { total: 0, touched: 0, untouched: 0, median_hours: nil, buckets: [], sampled: false }
        return empty if leads.empty?

        ids = leads.map(&:first)
        firsts = {}
        [
          my_versions.where(item_type: 'Lead', event: 'update', item_id: ids)
                     .group(:item_id, :whodunnit).minimum(:created_at),
          FollowUp.with_deleted.where(followable_type: 'Lead', followable_id: ids, created_by: @uids)
                  .group(:followable_id, :created_by).minimum(:created_at),
          Note.with_deleted.where(notable_type: 'Lead', notable_id: ids, created_by: @uids)
              .group(:notable_id, :created_by).minimum(:created_at),
          CallLog.where(lead_id: ids, user_id: @uids).group(:lead_id, :user_id).minimum(:called_at)
        ].each do |h|
          h.each do |(lead_id, who), at|
            key = [lead_id, who.to_i]
            firsts[key] = at if at && (firsts[key].nil? || at < firsts[key])
          end
        end

        hours = leads.filter_map do |id, created, assigned, holder|
          first = firsts[[id, holder]]
          next unless first

          start = [assigned, created].compact.max
          [(first - start) / 3600.0, 0].max
        end

        counts = SPEED_BUCKETS.to_h { |k, _, _| [k, 0] }
        hours.each do |h|
          key = SPEED_BUCKETS.find { |_, _, max| max.nil? || h <= max }.first
          counts[key] += 1
        end

        total = leads.size
        rows = SPEED_BUCKETS.map do |key, label, _|
          { key: key, label: label, count: counts[key], share: (counts[key] * 100.0 / total).round(1) }
        end
        untouched = total - hours.size
        rows << { key: :never, label: 'Not touched yet', count: untouched, share: (untouched * 100.0 / total).round(1) }

        sorted = hours.sort
        median = sorted.empty? ? nil : (sorted.size.odd? ? sorted[sorted.size / 2] : (sorted[sorted.size / 2 - 1] + sorted[sorted.size / 2]) / 2)

        { total: total, touched: hours.size, untouched: untouched, median_hours: median,
          within_day: counts[:hour] + counts[:day], buckets: rows, sampled: total >= SPEED_SAMPLE }
      end

      # --- pipeline (as of today) ---------------------------------------------

      def pipeline
        leads = Lead.where(assigned_to_id: @uids)
        by_stage = leads.group(:lead_status_id).count
        total = by_stage.values.sum
        open_count = by_stage.reject { |id, _| closed_stage_ids.include?(id) }.values.sum

        positions = LeadStatus.with_deleted.pluck(:id, :position).to_h
        stages = by_stage.map do |id, n|
          tone = stage_tone(id)
          { title: id ? (stage_titles[id].presence || 'Unknown stage') : 'No stage', count: n, tone: tone,
            share: total.positive? ? (n * 100.0 / total).round(1) : 0, position: positions[id] || 999 }
        end.sort_by { |r| [r[:position], -r[:count]] }

        open_rel = leads.where('leads.lead_status_id IS NULL OR leads.lead_status_id NOT IN (?)', closed_stage_ids)
        temp_titles = ClientStatus.with_deleted.pluck(:id, :title).to_h
        temps = open_rel.group(:client_status_id).count
        # Coloured by what the status says (client_statuses is tenant data, so
        # matched by word), not by list position.
        temperature = temps.sort_by { |id, n| [id.nil? ? 1 : 0, -n] }.map do |id, n|
          title = id ? (temp_titles[id].presence || 'Unknown') : 'Not graded'
          tone =
            case title.downcase
            when /hot/ then :hot
            when /warm/ then :warm
            when /cold/ then :cold
            else id ? :other : :none
            end
          { title: title, count: n, tone: tone,
            share: open_count.positive? ? (n * 100.0 / open_count).round(1) : 0 }
        end

        { total: total, open: open_count, stages: stages, temperature: temperature }
      end

      # --- follow-up discipline -----------------------------------------------

      def follow_up_discipline
        mine = FollowUp.where(assigned_to_id: @uids)
        open = mine.where(is_complete: false)

        # Follow-ups that fell due in the part of the range that has happened.
        due  = mine.where(date: elapsed_range)
        due_n  = due.count
        done_n = due.where(is_complete: true).count

        {
          open: open.count,
          overdue: open.where('follow_ups.date < ?', today.beginning_of_day).count,
          due_today: open.where(date: today.all_day).count,
          next_week: open.where(date: (today + 1).beginning_of_day..(today + 7).end_of_day).count,
          due: due_n,
          done: done_n,
          missed: due_n - done_n,
          rate: due_n.positive? ? (done_n * 100.0 / due_n).round(1) : nil
        }
      end

      # --- calls --------------------------------------------------------------

      def calls
        rel = CallLog.where(user_id: @uids, called_at: time_range)
        by_type = rel.group(:call_type).count.transform_keys(&:to_s)
        out = rel.where(call_type: CallLog.call_types[:OUTGOING])
        connected = out.where('call_logs.duration > 0')

        {
          total: by_type.values.sum,
          incoming: by_type['INCOMING'].to_i,
          outgoing: by_type['OUTGOING'].to_i,
          missed: by_type['MISSED'].to_i,
          connected: connected.count,
          talk_seconds: rel.sum(:duration).to_i,
          avg_seconds: connected.average(:duration)&.round,
          ever_logged: CallLog.where(user_id: @uids).exists?
        }
      end

      # --- sources ------------------------------------------------------------

      # This period's leads by source and project, with how many were won.
      def sources
        cohort = Lead.where(assigned_to_id: @uids, created_at: time_range)
        sale_ids = role_ids('sale', 'token')

        build = lambda do |column, names|
          counts = cohort.group(column).count
          won = cohort.where(lead_status_id: sale_ids).group(column).count
          total = counts.values.sum
          counts.sort_by { |_, n| -n }.first(6).map do |id, n|
            { title: id ? (names[id].presence || 'Unknown') : 'Not set', count: n, won: won[id].to_i,
              share: total.positive? ? (n * 100.0 / total).round(1) : 0 }
          end
        end

        {
          sources: build.call(:lead_source_id, LeadSource.with_deleted.pluck(:id, :title).to_h),
          projects: build.call(:lead_project_id, LeadProject.with_deleted.pluck(:id, :title).to_h)
        }
      end

      # --- timeline -----------------------------------------------------------

      # The latest things the selection did in the range, newest first. Each
      # event carries who did it, which the group view shows.
      def timeline(lead_versions)
        events = lead_versions.map do |v|
          { at: v[:at], kind: v[:to] ? :stage : :edit, lead_id: v[:lead_id], user_id: v[:user_id],
            detail: v[:to] ? (stage_titles[v[:to]].presence || 'another stage') : nil }
        end

        FollowUp.with_deleted.where(created_by: @uids, created_at: time_range)
                .includes(:task_type).order(created_at: :desc).limit(TIMELINE_SIZE).each do |f|
          events << { at: f.created_at, kind: :follow_up, user_id: f.created_by,
                      lead_id: (f.followable_id if f.followable_type == 'Lead'),
                      # The association shadows the legacy free-text column.
                      detail: f.task_type&.title.presence || f.read_attribute(:task_type).presence || 'Follow-up',
                      due: f.date }
        end

        Note.where(created_by: @uids, created_at: time_range)
            .order(created_at: :desc).limit(TIMELINE_SIZE).each do |n|
          events << { at: n.created_at, kind: :note, user_id: n.created_by,
                      lead_id: (n.notable_id if n.notable_type == 'Lead'),
                      detail: ActionController::Base.helpers.strip_tags(n.message.to_s).squish.truncate(90) }
        end

        CallLog.where(user_id: @uids, called_at: time_range)
               .order(called_at: :desc).limit(TIMELINE_SIZE).each do |c|
          events << { at: c.called_at, kind: :call, user_id: c.user_id, lead_id: c.lead_id, call_type: c.call_type,
                      detail: c.caller_name.presence || c.phone_number, seconds: c.duration.to_i }
        end

        events = events.select { |e| e[:at] }.sort_by { |e| -e[:at].to_f }.first(TIMELINE_SIZE)
        names = Lead.with_deleted.where(id: events.filter_map { |e| e[:lead_id] }.uniq)
                    .pluck(:id, :name, :code).to_h { |id, name, code| [id, name.presence || code.presence || "Lead ##{id}"] }
        events.each do |e|
          e[:lead_name] = names[e[:lead_id]] if e[:lead_id]
          e[:actor] = first_name(e[:user_id]) if e[:user_id]
        end
      end

      # --- insights -----------------------------------------------------------

      def insights(r)
        out = []
        who = group? ? 'The selection' : first_name(@uids.first)

        rank = r[:rank]
        if group?
          best = r[:members].select { |m| m[:peer_index] }.max_by { |m| m[:peer_index] }
          if best && r[:members].size > 1
            out << "#{best[:name]} leads the selection, ahead of #{best[:peer_index]}% of the team across the core KPIs."
          end
          worst = r[:members].max_by { |m| m[:overdue] }
          out << "#{worst[:name]} holds the most overdue follow-ups (#{worst[:overdue]})." if worst && worst[:overdue].positive?
        elsif rank[:position] && rank[:of] > 1
          line = "Ranked ##{rank[:position]} of #{rank[:of]} #{rank[:basis]}"
          line += r[:peer_index] ? ", ahead of #{r[:peer_index]}% of colleagues across the core KPIs." : '.'
          out << line
        end

        # An average under one is too thin to be "2× the team" or "100% below".
        compared = r[:peers].select { |p| p[:avg] >= 1 }
        if compared.size > 1 && rank[:of] > @uids.size
          per = group? ? ' per person' : ''
          best  = compared.max_by { |p| p[:mine] / p[:avg] }
          worst = compared.min_by { |p| p[:mine] / p[:avg] }
          ratio = best[:mine] / best[:avg]
          if ratio >= 1.2
            out << "#{best[:label]}#{per} is #{ratio.round(1)}× the team average (#{fmt(best[:mine])} vs #{fmt(best[:avg])})."
          end
          gap = ((1 - worst[:mine] / worst[:avg]) * 100).round
          if worst != best && gap >= 25
            out << "#{worst[:label]}#{per} is #{gap}% below the team average (#{fmt(worst[:mine])} vs #{fmt(worst[:avg])})."
          end
        end

        moves = r[:stage_moves]
        if moves[:closed].positive?
          out << "#{who} moved #{moves[:closed]} #{'lead'.pluralize(moves[:closed])} to #{stage_map.describe('sale')} in this period."
        end

        fu = r[:follow_ups]
        if fu[:overdue].positive?
          share = fu[:open].positive? ? " (#{(fu[:overdue] * 100.0 / fu[:open]).round}% of open)" : ''
          out << "#{fu[:overdue]} #{'follow-up'.pluralize(fu[:overdue])} overdue#{share}."
        end
        if fu[:rate] && fu[:due] >= 5
          out << "#{fu[:rate].round}% of the follow-ups that fell due in this period were completed."
        end

        sp = r[:speed]
        if sp[:total].positive?
          out << "Median first touch on a new lead: #{hours_label(sp[:median_hours])}." if sp[:median_hours]
          if sp[:untouched].positive?
            out << "#{sp[:untouched]} of this period's #{sp[:total]} leads have not been touched yet."
          end
        end

        act = r[:activity]
        if act[:elapsed_days].positive?
          out << "Active on #{act[:active_days]} of #{act[:elapsed_days]} days; longest streak #{act[:streak]} #{'day'.pluralize(act[:streak])}."
        end

        out << "No calls are logged for #{group? ? 'anyone selected' : 'this person'} yet, so the call KPIs read 0." unless r[:calls][:ever_logged]

        out.first(7)
      end

      def fmt(v)
        v == v.round ? v.round.to_s : v.round(1).to_s
      end

      def hours_label(h)
        return "#{(h * 60).round} min" if h < 1
        return "#{h.round(1)} h" if h < 48

        "#{(h / 24).round(1)} days"
      end
    end
  end
end
