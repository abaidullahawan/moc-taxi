# frozen_string_literal: true

# Dashboard payload for CRM-catalogue tenants.
#
# Why this exists separately from DashboardAnalytics: that concern answers
# money questions (sales, purchases, expenses, salaries, stock) by reading
# purchase_sale_details / expense_entries / keepr_postings. On a CRM tenant
# those tables are empty by design — the tenant never raises an invoice — so
# every panel it builds renders zero and the dashboard says nothing.
#
# The CRM catalogue's subject is the pipeline instead: leads, their stage, who
# they are assigned to, and whether the follow-up promised on them actually
# happened. See DashboardHelper::DASHBOARD_CATALOGUE_BY_SYS_TYPE for which
# sys_types route here.
#
# Both Lead and FollowUp are acts_as_paranoid, so the default scope already
# excludes soft-deleted rows; nothing here re-filters on deleted_at.
module DashboardCrm
  extend ActiveSupport::Concern

  # Lead visibility is not defined here: V2::Concerns::LeadsDashboardStats
  # already owns that rule (and is the one the v2 leads index uses), so the
  # dashboard borrows it rather than keeping a second copy that could drift.
  # Note it grants developer? the full Lead.all scope, which
  # User#visible_team_member_ids — used for follow-ups — does not.
  include V2::Concerns::LeadsDashboardStats
  include DashboardRole

  included do
    # The view side reads this through DashboardHelper#dashboard_crm?, which
    # delegates here so the catalogue is decided in exactly one place.
    helper_method :dashboard_crm?, :crm_personal_dashboard?, :crm_dashboard_role if respond_to?(:helper_method)
  end

  # Stages that mean the lead is out of play. Counted out of the funnel's
  # "working" figure so a dead lead does not read as pipeline.
  CRM_CLOSED_STAGES = ['Closed', 'Token'].freeze
  CRM_LOST_STAGES   = ['Dead'].freeze

  # True when this tenant's sys_type maps to the 'crm' catalogue.
  def dashboard_crm?
    DashboardHelper::DASHBOARD_CATALOGUE_BY_SYS_TYPE[pos_setting_sys_type] == 'crm'
  end

  # The four CRM layouts, from DashboardRole#dashboard_role:
  #
  #   owner      developer / super admin / system operator — the whole book:
  #              where leads come from, how they are routed, who works them
  #   manager    admin — the team first (who is drowning), then the pipeline;
  #              lead origin (project / source mix) is the owner's question
  #   team_lead  anyone else with team members — their agenda and their team
  #   agent      everyone else — their own agenda and activity
  #
  # owner and manager are the roles LeadsDashboardStats#get_leads_scope_for_role
  # grants Lead.all, so a "manager" layout always describes every lead.
  def crm_dashboard_role
    @crm_dashboard_role ||=
      case dashboard_role
      when :owner, :system_operator then :owner
      when :admin then :manager
      else current_user&.has_team_members? ? :team_lead : :agent
      end
  end

  # True for the roles that work a slice of the pipeline rather than run it.
  # These users get a personal dashboard: their agenda and their own activity
  # instead of routing speed, source conversion and lead origin, which are
  # questions about the whole intake and read as noise (or a one-row table) on
  # one agent's book.
  def crm_personal_dashboard?
    %i[team_lead agent].include?(crm_dashboard_role)
  end

  # Cached for 5 minutes. Uncached this is ~630ms across eight grouped
  # aggregates over every lead and follow-up row (13,425 / 6,236 here) — no
  # single hot query to optimise, just the count of full scans. The grouping
  # columns on leads are all indexed; follow_ups has no index on is_complete or
  # date, but adding one means a migration, and db:migrate rewrites schema.rb
  # wholesale in this repo, so the cache is the cheaper fix.
  #
  # Keyed on tenant AND user. Both are required: every tenant has its own
  # database, and the payload is now per-user because follow-up visibility
  # follows team membership — a tenant-only key would serve one agent's backlog
  # to another, which is a data leak, not just a wrong number.
  #
  # The window is short: these are operational counts an agent watches change
  # during the day, and a longer TTL would show them stale work.
  #
  # range: a V2::Analytics::SummaryRange, or nil. CRM Summary passes the
  # page's date range and every lead panel becomes a COHORT view — the leads
  # created inside it (the same reading CRM Team Performance uses) — with the
  # intake trend bucketed to it and Pipeline movement covering it. The home
  # dashboard passes nil and keeps its standing, all-leads view. Follow-up
  # backlog figures (open / overdue / due today) are operational snapshots of
  # now either way.
  #
  # A personal dashboard (crm_personal_dashboard?) skips the manager panels
  # entirely rather than building and hiding them, and adds the agenda; the
  # manager layout skips lead origin the same way. The role is part of the
  # cache key: a user promoted to admin must not be served their old personal
  # payload for five minutes.
  def crm_dashboard_payload(range: nil)
    @crm_range = range
    role     = crm_dashboard_role
    personal = crm_personal_dashboard?
    Rails.cache.fetch(
      ['dashboard/crm/v5', RequestStore.store[:company_type], current_user&.id, role,
       range && [range.key, range.from, range.to]],
      expires_in: 5.minutes
    ) do
      payload = {
        range:        range&.to_h,
        intake:       crm_intake_payload,
        funnel:       crm_funnel_payload,
        follow_ups:   crm_follow_up_payload,
        trend:        crm_lead_trend,
        temperature:  crm_temperature_payload,
        workload:     crm_follow_up_workload,
        activity:     crm_activity_payload(by: personal ? current_user : nil)
      }

      if personal
        payload[:agenda] = crm_agenda_payload
        # A team lead's follow-up figures already include the team (see
        # User#visible_team_member_ids), so they get the per-agent table to
        # see whose those are. A lone agent's table would be one row: theirs.
        payload[:agents] = crm_agent_payload if role == :team_lead
      else
        payload.merge!(
          agents:       crm_agent_payload,
          routing:      crm_routing_payload,
          source_yield: crm_source_yield
        )
        if role == :owner
          payload[:projects] = crm_breakdown(:lead_project_id, LeadProject)
          payload[:sources]  = crm_breakdown(:lead_source_id, LeadSource)
        end
      end

      payload
    end
  ensure
    @crm_range = nil
  end

  private

  # The follow-ups this user is allowed to see, matching
  # V2::Zerobase::FollowUpsController#follow_ups_visible_scope exactly so the
  # dashboard's counts and the listing's counts cannot drift apart.
  #
  # Note this makes the dashboard per-user, not per-tenant. A super admin sees
  # the whole company; an agent sees their own book. That is the same rule the
  # rest of the CRM already applies, and a dashboard that disagreed with the
  # page it links to would be worse than one showing a smaller number.
  def crm_visible_follow_ups
    FollowUp.where(assigned_to_id: current_user.visible_team_member_ids)
  end

  # The leads this user is allowed to see. Delegates to the v2 leads index's
  # own rule so the funnel cannot disagree with the list it links to.
  #
  # This is a DIFFERENT rule from crm_visible_follow_ups above, and
  # deliberately so — leads grant developer?/admin the whole tenant while
  # follow-ups go by team membership. Unifying them here would mean overriding
  # one of the two listings' behaviour from the dashboard, which is not this
  # code's call to make.
  def crm_visible_leads
    scope = get_leads_scope_for_role
    @crm_range ? scope.where(created_at: @crm_range.time_range) : scope
  end

  # Leads taken in the range and in the period before it, for the New leads
  # card's delta. nil without a range (the home dashboard reads its own
  # month figure off the trend).
  def crm_intake_payload
    return nil unless @crm_range

    all_visible = get_leads_scope_for_role
    {
      current: all_visible.where(created_at: @crm_range.time_range).count,
      previous: @crm_range.previous && all_visible.where(created_at: @crm_range.previous.time_range).count
    }
  end

  # Lead counts per stage, largest first, plus the headline totals.
  #
  # Grouped on lead_status_id and joined to titles in Ruby rather than with a
  # SQL join: lead_status_id is nullable (333 rows here have no stage at all)
  # and an inner join would drop them silently — the same trap recorded for the
  # expense-entries listing.
  def crm_funnel_payload
    by_id  = crm_visible_leads.group(:lead_status_id).count
    titles = LeadStatus.pluck(:id, :title).to_h

    rows = by_id.map do |status_id, count|
      { id: status_id, title: titles[status_id] || 'Unassigned', count: count }
    end.sort_by { |r| -r[:count] }

    total  = rows.sum { |r| r[:count] }
    closed = rows.select { |r| CRM_CLOSED_STAGES.include?(r[:title]) }.sum { |r| r[:count] }
    lost   = rows.select { |r| CRM_LOST_STAGES.include?(r[:title]) }.sum { |r| r[:count] }

    {
      rows: rows,
      total: total,
      closed: closed,
      lost: lost,
      working: total - closed - lost,
      # Conversion against every lead ever taken, which is the honest
      # denominator: a rate against "working only" would climb as leads are
      # marked dead, which is the wrong incentive to put on a dashboard.
      conversion: total.positive? ? ((closed.to_f / total) * 100).round(1) : nil
    }
  end

  # The follow-up promise: how much is open, and how much of it is late.
  #
  # `overdue` is deliberately its own figure rather than folded into `open`.
  # On a neglected pipeline these two are nearly equal, and a single "open"
  # number would hide that — the point of the panel is that the gap is visible.
  #
  # Every figure here MUST match what the follow-ups listing shows, because the
  # cards link to it: a card reading 5,095 that opens an empty table is worse
  # than no card. That means copying three of the listing's rules exactly
  # (V2::Zerobase::FollowUpsController):
  #
  #   1. visibility — follow_ups_visible_scope filters to the current user's
  #      visible_team_member_ids. Counting tenant-wide is what produced 5,095
  #      against a listing showing 0: the developer login's visible set is just
  #      itself, and none of the 6,231 rows are assigned to it.
  #   2. the overdue boundary is `date < beginning_of_day`, not `< now`, so
  #      anything earlier today reads as due rather than late.
  #   3. "complete" is excluded only for Lead follow-ups (a complete follow-up
  #      on any other followable still counts as open there).
  def crm_follow_up_payload
    visible = crm_visible_follow_ups
    active  = visible.where.not(followable_type: 'Lead', is_complete: true)

    {
      total:     visible.count,
      completed: visible.where(followable_type: 'Lead', is_complete: true).count,
      open:      active.count,
      overdue:   active.where('follow_ups.date < ?', Time.current.beginning_of_day).count,
      due_today: active.where(date: Time.zone.today.all_day).count,
      upcoming:  active.where('follow_ups.date > ?', Time.zone.today.end_of_day)
                       .where('follow_ups.date <= ?', 7.days.from_now.end_of_day).count,
      # Whether this user can see any follow-up at all. Distinguishes "you are
      # up to date" from "none of this tenant's follow-ups are assigned to
      # you" — on the developer login the second is true and the first is not,
      # and a card reading "Nothing outstanding" over a tenant with 5,095
      # overdue would be a lie by omission.
      any_visible: visible.exists?
    }
  end

  # Lead volume by project / source. Same nullable-FK reasoning as the funnel:
  # 4,901 leads here carry no project, and they are a real segment (untagged
  # intake), not a row to drop.
  def crm_breakdown(foreign_key, klass, limit: 8)
    by_id  = crm_visible_leads.group(foreign_key).count
    titles = klass.pluck(:id, :title).to_h

    rows = by_id.map do |id, count|
      { title: titles[id] || 'Unassigned', count: count }
    end.sort_by { |r| -r[:count] }

    { rows: rows.first(limit), total: rows.sum { |r| r[:count] } }
  end

  # Per-agent load: leads held, and the follow-up backlog behind them.
  #
  # Ordered by overdue rather than by lead count, because the question this
  # panel answers is "who needs help", not "who is biggest".
  def crm_agent_payload(limit: 8)
    lead_counts = crm_visible_leads.group(:assigned_to_id).count
    return { rows: [] } if lead_counts.blank?

    # Same active/overdue definition as crm_follow_up_payload, so an agent's
    # row sums toward the headline cards instead of using a looser rule.
    active_fu  = crm_visible_follow_ups.where.not(followable_type: 'Lead', is_complete: true)
    open_fu    = active_fu.group(:assigned_to_id).count
    overdue_fu = active_fu.where('follow_ups.date < ?', Time.current.beginning_of_day)
                          .group(:assigned_to_id).count

    names = User.where(id: lead_counts.keys.compact).pluck(:id, :name).to_h


    dup_names = names.values.tally.select { |_, n| n > 1 }.keys.to_set

    rows = lead_counts.map do |user_id, leads|
      base_name = names[user_id]
      {
        name:    base_name.nil? ? 'Unassigned' : (dup_names.include?(base_name) ? "#{base_name} (##{user_id})" : base_name),
        leads:   leads,
        open:    open_fu[user_id].to_i,
        overdue: overdue_fu[user_id].to_i
      }
    end

    # Lead visibility and follow-up visibility are different rules (see
    # crm_visible_leads), so a user can see an agent's leads but none of their
    # follow-ups — the developer login is exactly that case. Sorting by overdue
    # then ranks a column that is uniformly zero and the panel looks broken, so
    # fall back to lead count and let the view drop the empty columns.
    has_follow_ups = rows.any? { |r| r[:open].positive? || r[:overdue].positive? }
    sorted = if has_follow_ups
               rows.sort_by { |r| [-r[:overdue], -r[:leads]] }
             else
               rows.sort_by { |r| -r[:leads] }
             end

    { rows: sorted.first(limit), follow_ups_visible: has_follow_ups }
  end

  # Twelve months of intake for the trend chart, ending with the CURRENT month.
  #
  # The window is (months - 1).months.ago, not months.months.ago: the latter
  # starts 12 months back and then steps 12 times, which ends on last month and
  # drops the current one off the end entirely. That put August's 658 on the
  # "this month" KPI card while September actually held 142.
  #
  # Filled forward from a single grouped count so a quiet month renders as a
  # zero rather than collapsing the axis — this tenant has exactly such a gap
  # (May 2026: 19 leads, against 8,544 in January).
  def crm_lead_trend(months: 12)
    if @crm_range
      counts = @crm_range.series(crm_visible_leads, 'leads.created_at', 'COUNT(*)')
      return @crm_range.buckets.each_with_index.map do |b, i|
        { label: b[:label], month: b[:label], year: b[:from].year, count: counts[i].to_i }
      end
    end

    start  = (months - 1).months.ago.beginning_of_month
    counts = crm_visible_leads.where(created_at: start..)
                 .group(Arel.sql("DATE_FORMAT(created_at, '%Y-%m')"))
                 .count

    (0...months).map do |i|
      month = (start + i.months)
      key   = month.strftime('%Y-%m')
      { label: "#{month.strftime('%b')} #{month.year.to_s.last(2)}", month: month.strftime('%b'), year: month.year, count: counts[key].to_i }
    end
  end

  # --- added analytics ------------------------------------------------------

  # Lead temperature (Hot / Warm / Cold), from client_status_id.
  #
  # NOTE the column trap: "Deal status" on the lead form is lead_status_id and
  # "Client status" is client_status_id — the names are the opposite way round
  # from what the labels suggest. This panel wants the Hot/Warm/Cold grading,
  # which is client_status_id.
  #
  # Ordered hottest-first by a fixed list rather than by count, because these
  # are a rank: showing Cold at the top because it is biggest buries the lede.
  # Unclassified is reported separately for the same reason it is in the other
  # breakdowns — here it is the majority (8,772 of 13,417), and hiding it would
  # imply the pipeline is graded when mostly it is not.
  CRM_TEMPERATURE_ORDER = ['Hot Lead', 'Warm Lead', 'Cold Lead'].freeze

  def crm_temperature_payload
    by_id  = crm_visible_leads.group(:client_status_id).count
    titles = ClientStatus.pluck(:id, :title).to_h

    named = by_id.filter_map do |id, count|
      title = titles[id]
      next if title.blank?

      { id: id, title: title, count: count }
    end

    graded      = named.sum { |r| r[:count] }
    ungraded    = by_id.sum { |_, v| v } - graded
    rank        = CRM_TEMPERATURE_ORDER.each_with_index.to_h
    named_rows  = named.sort_by { |r| [rank[r[:title]] || 99, -r[:count]] }

    {
      rows: named_rows,
      graded: graded,
      ungraded: ungraded,
      total: graded + ungraded
    }
  end

  # How fast an arriving lead reaches an agent, from created_at -> assigned_at.
  #
  # Reported as a DISTRIBUTION, not as an average or a median.
  #
  # The lag here is sharply bimodal: 5,835 leads assigned inside an hour
  # against 6,406 assigned more than 30 days later — the signature of a bulk
  # back-assignment sitting on top of genuine fast routing. Every single-number
  # summary lands in the gap between those two populations and describes
  # neither. The mean is 2,960 hours; the median is 223 days, because the
  # 50th percentile falls just past the 46.9% cliff. Both are arithmetically
  # correct and both are useless, so the panel shows the buckets instead and
  # lets the two populations be visible as two populations.
  #
  # Rows with assigned_at < created_at are excluded rather than clamped to
  # zero: ~941 rows here have that shape, and counting them as instant
  # assignments would flatter the figure with data that is simply wrong.
  CRM_ROUTING_BUCKETS = [
    ['Within the hour', 0,     60],
    ['Same day',        60,    1_440],
    ['Within a week',   1_440, 10_080],
    ['Within a month',  10_080, 43_200],
    ['Longer',          43_200, nil]
  ].freeze

  def crm_routing_payload
    scope = crm_visible_leads
            .where.not(assigned_at: nil)
            .where('leads.assigned_at >= leads.created_at')

    total = scope.count
    return { total: 0, rows: [] } if total.zero?

    # One grouped query rather than five counts: CASE the duration into its
    # bucket index in SQL and group on that.
    #
    # Read with select/pluck rather than .group(sql).count. A grouped count on
    # a multi-branch CASE comes back keyed on nil here — Rails cannot work out
    # the result column for that expression and hands every row the same nil
    # key, so the counts silently collapse into one bucket. (A two-branch CASE
    # happens to key correctly, which makes this look like it works until a
    # branch is added.) Naming the column explicitly avoids the guess.
    diff   = 'TIMESTAMPDIFF(MINUTE, leads.created_at, leads.assigned_at)'
    bucket = <<~SQL.squish
      CASE
        WHEN #{diff} < 60 THEN 0
        WHEN #{diff} < 1440 THEN 1
        WHEN #{diff} < 10080 THEN 2
        WHEN #{diff} < 43200 THEN 3
        ELSE 4
      END
    SQL

    counts = scope
             .group(Arel.sql("#{bucket}"))
             .pluck(Arel.sql("#{bucket} AS bucket_index"), Arel.sql('COUNT(*)'))
             .to_h

    rows = CRM_ROUTING_BUCKETS.each_with_index.map do |(label, _, _), i|
      count = counts[i].to_i
      { title: label, count: count, share: ((count.to_f / total) * 100).round(1) }
    end

    {
      total: total,
      rows: rows,
      within_hour_pct: rows.first[:share],
      unassigned: crm_visible_leads.where(assigned_to_id: nil).count
    }
  end

  # What the open follow-up book is made of: by task type and by priority.
  #
  # Uses the same `active` definition as the headline cards (visible to this
  # user, and complete-Lead rows excluded) so the segments sum to the Open KPI
  # rather than to some looser total.
  def crm_follow_up_workload
    active = crm_visible_follow_ups.where.not(followable_type: 'Lead', is_complete: true)
    total  = active.count
    return { total: 0, task_types: [], priorities: [] } if total.zero?

    titles = TaskType.pluck(:id, :title).to_h
    by_task = active.group(:task_type_id).count.map do |id, count|
      { title: titles[id] || 'Unspecified', count: count }
    end.sort_by { |r| -r[:count] }

    # Priority is a free-text column, so it is normalised here and ordered by
    # urgency rather than alphabetically (High must not sort under Low).
    # Values arrive in mixed case ("High" and "high" both occur), so they are
    # folded to a single key and titlecased for display — otherwise the same
    # priority renders as two rows.
    rank = { 'high' => 0, 'medium' => 1, 'low' => 2 }
    by_priority = active.group(:priority).count
                        .each_with_object(Hash.new(0)) { |((p), count), acc| acc[p.to_s.downcase] += count }
                        .map do |key, count|
      { title: key.presence ? key.capitalize : 'Unset', count: count, key: key }
    end.sort_by { |r| [rank[r[:key]] || 9, -r[:count]] }

    { total: total, task_types: by_task.first(6), priorities: by_priority }
  end

  # Recent pipeline movement, read from PaperTrail.
  #
  # This is the one panel that answers "is anyone working this?" — every other
  # figure on the page is a standing total that looks identical whether the
  # team touched the CRM today or not.
  #
  # Two caveats drove the implementation:
  #   * #changeset returns {} on this codebase, so object_changes is matched as
  #     raw YAML text rather than through PaperTrail's diff API.
  #   * versions has no index on created_at (only item_type/item_id), so this
  #     is a scan. It is bounded to 30 days and kept to a handful of counts;
  #     at ~96k rows it runs in ~150ms, but versions grows without bound, so if
  #     this panel starts dragging, that index is the fix rather than dropping
  #     the window.
  #
  # by: a User, for the personal dashboard. Unscoped, these counts are the
  # whole company's — which a staff member must not be shown — so each is
  # narrowed to the versions that user wrote (whodunnit, set on every request
  # by set_paper_trail_whodunnit; ~92% of recent Lead/FollowUp versions carry
  # it, the rest are imports and jobs, which are nobody's own work anyway).
  # Reassignments are an admin action, so the personal set counts follow-ups
  # completed in their place.
  def crm_activity_payload(days: 30, by: nil)
    # With a range, the window is the range itself (to its end, not to now).
    since = @crm_range ? @crm_range.time_range.first : days.days.ago
    till  = @crm_range ? @crm_range.time_range.last : Time.current
    days  = @crm_range.days if @crm_range

    # versions has no index on created_at (only item_type/item_id), so a date
    # filter reads every Lead version ever written — 32k rows to reach the 8k
    # recent ones. Since ids are monotonic, one indexed lookup for the first id
    # in the window turns that into a primary-key range seek. Both conditions
    # are kept: the id bound does the narrowing, created_at stays for
    # correctness so the count cannot drift if ids are ever backfilled.
    first_id = PaperTrail::Version.where(created_at: since..till).order(:id).pick(:id)
    return crm_empty_activity(days) if first_id.nil?

    window = PaperTrail::Version.where(created_at: since..till).where(id: first_id..)
    window = window.where(whodunnit: by.id.to_s) if by

    # One pass over the Lead versions rather than three: each count is a text
    # LIKE over object_changes, so running them separately sweeps the same
    # rows three times for one result.
    lead_row = window
               .where(item_type: 'Lead')
               .pick(
                 Arel.sql("SUM(event = 'create')"),
                 Arel.sql("SUM(event = 'update' AND object_changes LIKE '%lead_status_id%')"),
                 Arel.sql("SUM(event = 'update' AND object_changes LIKE '%assigned_to_id%')")
               )

    payload = {
      days: days,
      leads_created: lead_row&.at(0).to_i,
      stage_changes: lead_row&.at(1).to_i,
      reassignments: lead_row&.at(2).to_i,
      follow_ups_logged: window.where(item_type: 'FollowUp', event: 'create').count
    }
    # The YAML object_changes writes for a false -> true flip. Matching the
    # whole diff, not just the column name, so reopening a follow-up (true ->
    # false) is not counted as finishing one.
    if by
      payload[:follow_ups_completed] =
        window.where(item_type: 'FollowUp', event: 'update')
              .where('object_changes LIKE ?', "%is_complete:\n- false\n- true%").count
    end
    payload
  end

  def crm_empty_activity(days)
    { days: days, leads_created: 0, stage_changes: 0, reassignments: 0, follow_ups_logged: 0,
      follow_ups_completed: 0 }
  end

  # The personal dashboard's agenda: what is due today, and the most recently
  # missed overdue follow-ups.
  #
  # Same visibility and "active" rules as crm_follow_up_payload, so the list
  # sits under the Due Today / Overdue cards without disagreeing with them.
  #
  # Overdue is newest-first on purpose. On this tenant 94% of open follow-ups
  # are already late, many by months; oldest-first would fill the list with
  # calls nobody is going to make and push yesterday's miss off the bottom.
  def crm_agenda_payload(limit: 8)
    active = crm_visible_follow_ups.where.not(followable_type: 'Lead', is_complete: true)
    today  = Time.zone.today

    due_today = active.where(date: today.all_day).order(:date).limit(limit).to_a
    overdue   = active.where('follow_ups.date < ?', Time.current.beginning_of_day)
                      .order(date: :desc).limit(limit).to_a

    rows       = due_today + overdue
    task_types = TaskType.where(id: rows.filter_map(&:task_type_id).uniq).pluck(:id, :title).to_h
    names      = User.where(id: rows.filter_map(&:assigned_to_id).uniq).pluck(:id, :name).to_h
    # Grouped per type: followable is polymorphic, so one includes() would be
    # one query per type anyway, and this keeps the payload plain hashes the
    # cache can hold instead of AR objects.
    followables = rows.group_by(&:followable_type).flat_map do |type, list|
      klass = type.safe_constantize
      next [] unless klass&.column_names&.include?('name')

      klass.where(id: list.map(&:followable_id)).pluck(:id, :name).map { |id, name| [[type, id], name] }
    end.to_h

    to_row = lambda do |fu|
      {
        id:              fu.id,
        date:            fu.date,
        followable_type: fu.followable_type,
        followable_id:   fu.followable_id,
        name:            followables[[fu.followable_type, fu.followable_id]],
        # fu[:task_type], not fu.task_type: belongs_to :task_type shadows the
        # legacy string column of the same name.
        task:            task_types[fu.task_type_id] || fu[:task_type].presence,
        priority:        fu.priority.to_s.downcase.presence,
        comment:         fu.comment.to_s.squish.truncate(90).presence,
        assignee:        names[fu.assigned_to_id]
      }
    end

    { due_today: due_today.map(&to_row), overdue: overdue.map(&to_row) }
  end

  # Which sources actually produce closed business, not just volume.
  #
  # The existing source panel ranks by lead count, which rewards whichever
  # channel is noisiest. This ranks by conversion, so a small source that
  # closes is visible next to a large one that does not.
  #
  # Sources below `min_leads` are dropped: with 22 closed leads in the whole
  # tenant, a source with 3 leads and 1 close would otherwise top the table at
  # 33% and read as the best channel available.
  def crm_source_yield(min_leads: 25, limit: 6)
    closed_ids = LeadStatus.where(title: CRM_CLOSED_STAGES).pluck(:id)
    totals     = crm_visible_leads.group(:lead_source_id).count
    closed     = closed_ids.any? ? crm_visible_leads.where(lead_status_id: closed_ids).group(:lead_source_id).count : {}
    titles     = LeadSource.pluck(:id, :title).to_h

    rows = totals.filter_map do |id, total|
      next if total < min_leads

      won = closed[id].to_i
      {
        title: titles[id] || 'Unassigned',
        total: total,
        closed: won,
        rate: ((won.to_f / total) * 100).round(2)
      }
    end

    { rows: rows.sort_by { |r| [-r[:rate], -r[:total]] }.first(limit), min_leads: min_leads }
  end
end
