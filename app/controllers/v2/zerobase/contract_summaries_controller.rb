# frozen_string_literal: true

class V2::Zerobase::ContractSummariesController < ApplicationController
  include SummaryPdf

  # Renewal windows, in days. A contracts desk works to a horizon — "what do I
  # have to act on before it lapses" — so the buckets are the page's spine
  # rather than an extra panel bolted on at the end.
  RENEWAL_HORIZON = 90
  RENEWAL_BUCKETS = [
    { key: 'overdue', label: 'Already lapsed', from: nil,  to: -1 },
    { key: 'week',    label: 'Within 7 days',  from: 0,    to: 7 },
    { key: 'month',   label: '8 – 30 days',    from: 8,    to: 30 },
    { key: 'quarter', label: '31 – 90 days',   from: 31,   to: 90 }
  ].freeze

  LIST_LIMIT = 50

  def index
    @today = Time.zone.today

    build_headline
    build_status_mix
    build_renewals
    build_intake
    build_by_type
    build_lists
    build_overview
    build_calendar
    return render_contracts_pdf if summary_pdf?

    render 'v2/zerobase/contract_summaries/index'
  end

  private

  # The register as of today -- the page has no range picker (SummaryPdf).
  def render_contracts_pdf
    contract_row = lambda do |c|
      [c.title.presence || c.reference_code.presence || "Contract ##{c.id}", c.contract_type&.name || '—',
       c.party_b_caption, c.status.to_s.titleize, c.expires_on&.strftime('%-d %b %Y') || '—']
    end

    render_summary_pdf(
      title: 'Contract Summary',
      period: "As of #{@today.strftime('%-d %b %Y')}",
      kpis: [
        { label: 'Contracts', value: pdf_count(@total_contracts), note: "#{pdf_count(@active_count)} active" },
        { label: 'Signed, last 30 days', value: pdf_count(@signed_30),
          note: @signed_30_pct.nil? ? 'no baseline' : "#{pdf_pct_change(@signed_30_pct)} vs the 30 days before" },
        { label: 'Due for renewal', value: pdf_count(@renewals_total), note: "lapsed or within #{RENEWAL_HORIZON} days" },
        { label: 'Active past expiry', value: pdf_count(@stale_active), note: 'marked active, expiry passed' },
        { label: 'No expiry date', value: pdf_count(@undated_count), note: 'active or draft, undated' }
      ],
      sections: [
        { title: 'Renewal pipeline', note: 'Active and draft contracts by when they expire.',
          columns: %w[Window Contracts], align: %i[left right],
          rows: @renewals.map { |b| [b[:label], pdf_count(b[:count])] },
          foot: ['Total', pdf_count(@renewals_total)] },
        { title: 'Renewal queue', note: "Soonest first, up to #{LIST_LIMIT}.",
          columns: ['Contract', 'Type', 'Party', 'Status', 'Expires'], align: %i[left left left left left],
          rows: @renewal_queue.map(&contract_row), empty: "Nothing expires in the next #{RENEWAL_HORIZON} days." },
        { title: 'Status mix', columns: %w[Status Contracts Share], align: %i[left right right],
          rows: @status_mix.map { |m| [m[:label], pdf_count(m[:count]), pdf_share(m[:count], @status_total)] },
          foot: ['Total', pdf_count(@status_total), ''] },
        { title: 'By contract type', columns: %w[Type Contracts Share], align: %i[left right right],
          rows: @by_type.map { |t| [t[:name], pdf_count(t[:count]), pdf_pct(t[:share])] },
          empty: 'No contracts have a type.' },
        { title: 'This year by month', columns: %w[Month Signed Expiring], align: %i[left right right],
          # Oldest first and up to this month: on paper it reads as a run.
          rows: @overview_by_month.reverse.first(@today.month).map { |m| [m[:label], pdf_count(m[:signed]), pdf_count(m[:expiring])] } },
        { title: 'Recent contracts', note: "The latest #{LIST_LIMIT}.",
          columns: ['Contract', 'Type', 'Party', 'Status', 'Expires'], align: %i[left left left left left],
          rows: @recent_contracts.map(&contract_row), empty: 'No contracts on record.' }
      ]
    )
  end

  def contracts
    Contract.all
  end

  # ---------------------------------------------------------------------------
  # Headline
  #
  # The old page led with "Today Contracts" and its day-on-day percentage. For a
  # contracts register that is close to meaningless: contracts are signed in
  # ones and twos, so a single signature reads as "+100% vs yesterday". The
  # headline is now the size and health of the book, with intake shown as a
  # 30-day rate where a rate is actually stable enough to mean something.
  # ---------------------------------------------------------------------------
  def build_headline
    @total_contracts = contracts.count
    @active_count = contracts.where(status: :active).count
    @draft_count = contracts.where(status: :draft).count
    @terminated_count = contracts.where(status: :terminated).count
    @expired_count = contracts.where(status: :expired).count

    @signed_30 = contracts.where(created_at: (@today - 29)..@today.end_of_day).count
    @signed_prev_30 = contracts.where(created_at: (@today - 59)..(@today - 30).end_of_day).count
    @signed_30_pct = pct_change(@signed_prev_30, @signed_30)

    # Contracts already past their expiry date but never moved off "active".
    # This is a data-hygiene number: it is the gap between what the register
    # says and what is actually in force, and nothing in the app surfaced it.
    @stale_active = contracts.where(status: :active)
                             .where.not(expires_on: nil)
                             .where(expires_on: ...@today)
                             .count
  end

  # Status mix across ALL four enum values. The previous page charted active vs
  # expired only, so draft and terminated contracts were invisible — a donut of
  # two slices that silently omitted part of the register.
  def build_status_mix
    counts = contracts.group(:status).count
    @status_mix = Contract.statuses.keys.map do |name|
      { key: name, label: name.titleize, count: counts[name].to_i }
    end
    @status_total = @status_mix.sum { |row| row[:count] }
  end

  # ---------------------------------------------------------------------------
  # Renewal pipeline — the page's reason to exist.
  # ---------------------------------------------------------------------------
  def build_renewals
    dated = contracts.where(status: %i[active draft]).where.not(expires_on: nil)

    @renewals = RENEWAL_BUCKETS.map do |bucket|
      scope =
        if bucket[:from].nil?
          dated.where(expires_on: ...@today)
        else
          dated.where(expires_on: (@today + bucket[:from])..(@today + bucket[:to]))
        end

      bucket.merge(count: scope.count)
    end

    @renewals_total = @renewals.sum { |b| b[:count] }

    # The working list: soonest first, because that is the order it gets done.
    @renewal_queue = dated.where(expires_on: ...(@today + RENEWAL_HORIZON))
                          .includes(:contract_type)
                          .order(:expires_on)
                          .limit(LIST_LIMIT)

    # Contracts with no expiry date at all. Evergreen or an omission — either
    # way they never appear in any renewal window, so they are stated rather
    # than silently excluded from the pipeline above.
    @undated_count = contracts.where(status: %i[active draft], expires_on: nil).count
  end

  # Daily intake over the trailing 30 days, for the sparkline. Every day in the
  # window is emitted, including zeros, so a quiet fortnight looks quiet rather
  # than collapsing into a shorter axis.
  def build_intake
    from = @today - 29
    by_day = contracts.where(created_at: from..@today.end_of_day)
                      .group('DATE(created_at)')
                      .count
                      .transform_keys { |k| k&.to_date }

    @intake_series = (from..@today).map do |date|
      { x: date.strftime('%d %b'), y: by_day[date].to_i }
    end
    @intake_peak = @intake_series.map { |p| p[:y] }.max.to_i
  end

  # Ranked by volume, one accent colour, share computed over the whole register
  # rather than the rows that happen to be visible.
  def build_by_type
    counts = contracts.joins(:contract_type).group('contract_types.name').count
    total = counts.values.sum

    @by_type = counts.map { |name, count|
      {
        name: name.presence || 'Unspecified',
        count: count,
        share: total.positive? ? (count.to_f / total * 100) : 0.0
      }
    }.sort_by { |row| -row[:count] }
  end

  def build_lists
    @expiring_soon = @renewal_queue
    @recent_contracts = contracts.includes(:contract_type)
                                 .order(created_at: :desc)
                                 .limit(LIST_LIMIT)
  end

  # ---------------------------------------------------------------------------
  # Reports rollups. Emitted for every bucket in range, zeros included.
  # ---------------------------------------------------------------------------
  def build_overview
    @overview_by_day = overview_by_day
    @overview_by_month = overview_by_month
    @overview_by_year = overview_by_year
  end

  # Trailing 30 days rather than month-to-date. On the 4th of a month, a
  # month-to-date table is four rows of near-zero — it says nothing about a
  # register that saw a dozen signings in the preceding fortnight. A rolling
  # window always carries the same amount of history regardless of the date.
  def overview_by_day
    start_d = @today - 29
    signed = counts_by(contracts.where(created_at: start_d.beginning_of_day..@today.end_of_day), 'DATE(created_at)')
    expiring = contracts.where.not(expires_on: nil)
                        .where(expires_on: start_d..@today)
                        .group(:expires_on).count
                        .transform_keys { |k| k&.to_date }

    (start_d..@today).reverse_each.map do |date|
      { label: date.strftime('%d %b %Y'), signed: signed[date].to_i, expiring: expiring[date].to_i }
    end
  end

  def overview_by_month
    signed = contracts.where(created_at: @today.beginning_of_year..@today.end_of_year)
                      .group('MONTH(created_at)').count.transform_keys(&:to_i)
    expiring = contracts.where.not(expires_on: nil)
                        .where(expires_on: @today.beginning_of_year..@today.end_of_year)
                        .group('MONTH(expires_on)').count.transform_keys(&:to_i)

    (1..12).reverse_each.map do |m|
      { label: Date.new(@today.year, m, 1).strftime('%B %Y'),
        signed: signed[m].to_i, expiring: expiring[m].to_i }
    end
  end

  def overview_by_year
    signed = contracts.group('YEAR(created_at)').count.transform_keys(&:to_i)
    expiring = contracts.where.not(expires_on: nil)
                        .group('YEAR(expires_on)').count.transform_keys(&:to_i)

    years = (signed.keys + expiring.keys).uniq.sort.reverse
    years = [@today.year] if years.empty?

    years.map do |y|
      { label: y.to_s, signed: signed[y].to_i, expiring: expiring[y].to_i }
    end
  end

  def counts_by(scope, sql)
    scope.group(Arel.sql(sql)).count.transform_keys { |k| k&.to_date }
  end

  def build_calendar
    @calendar_data = Hash.new { |h, k| h[k] = { contracts: 0, active_contracts: 0, expire_contracts: 0 } }

    contracts.group('DATE(created_at)').count.each do |date, count|
      next if date.nil?

      @calendar_data[date.to_date.to_s][:contracts] = count
    end

    contracts.where(status: :active).group('DATE(created_at)').count.each do |date, count|
      next if date.nil?

      @calendar_data[date.to_date.to_s][:active_contracts] = count
    end

    contracts.where.not(expires_on: nil).group(:expires_on).count.each do |date, count|
      next if date.nil?

      @calendar_data[date.to_date.to_s][:expire_contracts] = count
    end

    @calendar_data = @calendar_data.to_h
  end

  # nil rather than 0 when there is no baseline, so the view can say "no
  # baseline" instead of claiming a flat period.
  def pct_change(previous, current)
    return nil if previous.to_i.zero?

    ((current - previous).to_f / previous * 100).round(1)
  end
end
