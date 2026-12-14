# frozen_string_literal: true

# Formatting for the CRM Summary's Team Performance tab and targets page.
module CrmTeamPerformanceHelper
  CTP_UP   = '<svg viewBox="0 0 12 12" aria-hidden="true"><path d="M6 2.5 10 8H2z" fill="currentColor"/></svg>'
  CTP_DOWN = '<svg viewBox="0 0 12 12" aria-hidden="true"><path d="M6 9.5 2 4h8z" fill="currentColor"/></svg>'

  # Change against the previous period of the same length, as a caret and a
  # percentage. `invert` is for figures where up is bad (Dead leads), so the
  # colour follows good/bad rather than direction; the caret still shows
  # direction, so colour is never the only signal.
  def ctp_delta(current, previous, invert: false, unit: '%')
    current = current.to_f
    previous = previous.to_f

    if previous.zero?
      return content_tag(:span, '—', class: 'dza-delta dza-delta--flat', title: 'Nothing in the previous period') if current.zero?

      return content_tag(:span, 'new', class: "dza-delta #{invert ? 'dza-delta--down' : 'dza-delta--up'}",
                                       title: 'Nothing in the previous period')
    end

    change = unit == 'pp' ? (current - previous).round(1) : ((current - previous) / previous * 100).round
    return content_tag(:span, "0#{unit}", class: 'dza-delta dza-delta--flat', title: 'vs previous period') if change.zero?

    good = invert ? change.negative? : change.positive?
    content_tag(:span, class: "dza-delta #{good ? 'dza-delta--up' : 'dza-delta--down'}", title: 'vs previous period') do
      safe_join([(change.positive? ? CTP_UP : CTP_DOWN).html_safe, "#{change.abs}#{unit}"])
    end
  end

  # A ratio as a percentage with one decimal; nil when the denominator is 0,
  # because "0.0%" of nothing reads as a measured result.
  def ctp_ratio(numerator, denominator)
    return nil unless denominator.to_f.positive?

    (numerator.to_f / denominator * 100).round(1)
  end

  def ctp_pct_label(value)
    value.nil? ? '—' : "#{value}%"
  end

  def ctp_minutes(minutes)
    m = minutes.to_i
    return "#{m} m" if m < 60

    "#{m / 60} h #{m % 60} m"
  end

  def ctp_number(value)
    v = value.to_f
    number_with_delimiter(v == v.round ? v.round : v.round(1))
  end

  # The current filter as query params, so links (a member row, the tabs) keep
  # the period the user is looking at.
  def ctp_filter_params(overrides = {})
    base = { period: @period }
    base[:from] = params[:from] if @period == 'custom'
    base[:to]   = params[:to] if @period == 'custom'
    base[:member] = @member if @member
    base[:members] = @members if @member.nil? && @members.present?
    base.merge(overrides).compact
  end

  def ctp_range_label(range)
    first, last = range.first, range.last
    same_year = first.year == last.year
    from = first.strftime(same_year ? '%-d %b' : '%-d %b %Y')
    "#{from} – #{last.strftime('%-d %b %Y')} · #{(last - first).to_i + 1}d"
  end

  # Title, one-line subject and the counting rule for each KPI's drill-down.
  CTP_KPI_META = {
    crm_minutes:     { label: 'Daily CRM Time',   hint: 'active CRM time per member per day', rule: 'One row per member per day with any active time' },
    raw_leads:       { label: 'Raw Leads',        hint: 'leads taken in this period',          rule: 'Leads created in the period, assigned to the team' },
    dead_leads:      { label: 'Dead Leads',       hint: 'of those, now marked Dead',           rule: "Leads created in the period whose stage is now Dead" },
    furnished_leads: { label: 'Furnished Leads',  hint: 'of those, with a follow-up task',     rule: 'Leads created in the period with at least one follow-up' },
    connected:       { label: 'Connected Calls',  hint: 'outgoing calls that connected',       rule: 'Outgoing call logs with any duration' },
    dialled:         { label: 'Dialled Numbers',  hint: 'outgoing calls made',                 rule: 'Outgoing call logs, by the agent who made them' },
    qualified_calls: { label: 'Qualified Calls',  hint: 'outgoing calls of 60s or longer',     rule: 'Outgoing call logs lasting at least 60 seconds' },
    visit_set:       { label: 'Visit Set',        hint: 'visit follow-ups scheduled',          rule: 'Visit follow-ups created in the period' },
    visit_done:      { label: 'Visit Done',       hint: 'visit follow-ups completed',          rule: 'Completed visit follow-ups dated in the period' },
    token:           { label: 'Token',            hint: 'of those, now at Token',              rule: 'Leads created in the period whose stage is now Token' },
    sale:            { label: 'Sale',             hint: 'leads taken in this period, now Closed', rule: 'Leads created in the period whose stage is now Closed' }
  }.freeze

  # The company's own stage roles and words (CrmStageMap), once per request.
  def crm_stage_map
    @crm_stage_map ||= CrmStageMap.current
  end

  # Label, hint and rule for a KPI, in this company's words: its own name for
  # the token stage and the visit task, and the stages it actually closes and
  # loses deals in ("now Converted", not "now Closed").
  def ctp_kpi_meta(kpi)
    base = CTP_KPI_META.fetch(kpi.to_sym)
    m = crm_stage_map
    visit = m.visit_word
    case kpi.to_sym
    when :dead_leads
      base.merge(hint: "of those, now marked #{m.describe('dead')}",
                 rule: "Leads created in the period whose stage is now #{m.describe('dead')}")
    when :token
      base.merge(label: m.token_word, hint: "of those, now at #{m.describe('token')}",
                 rule: "Leads created in the period whose stage is now #{m.describe('token')}")
    when :sale
      base.merge(hint: "leads taken in this period, now #{m.describe('sale')}",
                 rule: "Leads created in the period whose stage is now #{m.describe('sale')}")
    when :visit_set
      base.merge(label: "#{visit} Set", hint: "#{visit.downcase} follow-ups scheduled",
                 rule: "#{visit} follow-ups created in the period (task: #{m.describe('visit_task')})")
    when :visit_done
      base.merge(label: "#{visit} Done", hint: "#{visit.downcase} follow-ups completed",
                 rule: "Completed #{visit.downcase} follow-ups dated in the period (task: #{m.describe('visit_task')})")
    else
      base
    end
  end

  def ctp_label(kpi)
    ctp_kpi_meta(kpi)[:label]
  end

  # A short label written with the generic words ("Visit set", "Token",
  # "Lead → Sale") in this company's words instead.
  def ctp_words(text)
    m = crm_stage_map
    text.to_s
        .gsub(/\bVisits\b/, m.visit_word.pluralize).gsub(/\bvisits\b/, m.visit_word.downcase.pluralize)
        .gsub(/\bVisit\b/, m.visit_word).gsub(/\bvisit\b/, m.visit_word.downcase)
        .gsub(/\bToken\b/, m.token_word)
  end

  # Is this KPI meaningful for this company? A company with no token stage,
  # say, gets no Token card or funnel step rather than a permanent zero.
  def ctp_uses?(kpi)
    crm_stage_map.uses?(kpi)
  end

  # Keep only the rows whose KPIs this company uses. A row is a Hash with
  # :key, or an Array whose KPI symbols sit at index/indices `at`.
  def ctp_used(rows, at: 0)
    rows.select do |row|
      keys = row.is_a?(Hash) ? [row[:key]] : Array(at).map { |i| row[i] }
      keys.all? { |k| !k.is_a?(Symbol) || ctp_uses?(k) }
    end
  end

  # The drill-down for one KPI, keeping the period and member in view.
  def ctp_kpi_path(kpi)
    crm_summary_team_records_path(ctp_filter_params(kpi: kpi))
  end

  def ctp_status(status)
    label, css =
      case status
      when :on_track then ['On track', 'dza-status--healthy']
      when :behind   then ['Behind', 'dza-status--low']
      when :at_risk  then ['At risk', 'dza-status--critical']
      else ['No target', 'ctp-status--none']
      end
    content_tag(:span, label, class: "dza-status #{css}")
  end
end
