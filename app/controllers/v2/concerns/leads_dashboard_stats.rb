# frozen_string_literal: true

module V2
  module Concerns
    # Dashboard tile data for v2 leads index (see _crm_dashboard_stats, _leads_dashboard_tile_row).
    module LeadsDashboardStats
      extend ActiveSupport::Concern

      private

      def get_leads_scope_for_role
        if current_user.super_admin? || current_user.admin? || current_user.developer?
          Lead.all
        elsif current_user.staff? || current_user.salesman?
          Lead.where(assigned_to_id: current_user.id)
        else
          Lead.none
        end
      end

      # The tiles over the leads list. Every tile whose count reads cms_data is
      # counted in ONE pass over the leads (count_leads_matching); each used to
      # be its own full scan -- about 26 per page load, 4 s on production on
      # 2026-11-17 for GET /leads.
      #
      # Every tile reads "filtered / overall": its count under the filter bar
      # over the same count for all of the page's leads (`overall`: the role
      # scope; Unassigned Leads passes its unassigned scope) -- Warm leads
      # "1 / 9". With no filter on, both are the same leads and one pass
      # serves for both.
      def assign_leads_dashboard_stats(filtered_relation = nil, overall: nil)
        base = filtered_relation || get_leads_scope_for_role.ransack(params[:q]).result
        overall ||= get_leads_scope_for_role
        @pos_setting ||= PosSetting.last
        today = Time.zone.today
        day_range = today.beginning_of_day..today.end_of_day

        total = base.count

        dead_ls = LeadStatus.find_by('LOWER(title) = ?', 'dead')
        closed_ls = LeadStatus.find_by('LOWER(title) = ?', 'closed')
        dead_q = dead_ls ? { 'lead_status_id_eq' => dead_ls.id } : { 'cms_data_cont' => 'dead' }
        closed_q = closed_ls ? { 'lead_status_id_eq' => closed_ls.id } : { 'cms_data_cont' => 'closed' }

        temperatures = CLIENT_TEMPERATURES.map do |t|
          [t, ClientStatus.where('LOWER(TRIM(title)) LIKE ?', "#{t[:slug]}%").pluck(:id)]
        end
        sources = LeadSource.any? ? LeadSource.order(:title).to_a : []
        deal_statuses = LeadStatus.any? ? LeadStatus.order(:title).to_a : nil

        conditions = { dead: deal_slug_condition('dead'), closed: deal_slug_condition('closed') }
        temperatures.each { |t, ids| conditions[[:temperature, t[:slug]]] = client_temperature_condition(t[:slug], ids) }
        sources.each { |src| conditions[[:source, src.id]] = lead_source_condition(src) }
        deal_statuses&.each { |ls| conditions[[:deal, ls.id]] = deal_label_condition(ls.title) }
        counts = count_leads_matching(base, conditions)

        themes = %w[all past today future]

        @leads_dash_analytics_cards = [
          {
            primary_label: 'Total leads', hint: 'Matching filters & role scope', quoted: false,
            count: total, theme: 'all', icon: 'fa-users', filter_q: {}
          },
          {
            primary_label: 'Dead leads', hint: 'Dead / lost deal status', quoted: false,
            count: counts[:dead], theme: 'past', icon: 'fa-ban', filter_q: dead_q
          },
          {
            primary_label: 'Closed leads', hint: 'Closed / won', quoted: false,
            count: counts[:closed], theme: 'today', icon: 'fa-lock', filter_q: closed_q
          },
          *client_temperature_cards(temperatures, counts)
        ]

        td = base.where(created_at: day_range).count
        ta = base.where(created_at: day_range).where.not(assigned_to_id: nil).count
        tu = [td - ta, 0].max

        @leads_dash_daily_cards = [
          {
            primary_label: "Today's leads", hint: 'Created today', quoted: false,
            count: td, theme: 'all', icon: 'fa-calendar', filter_q: {
              'created_at_gteq' => day_range.begin, 'created_at_lteq' => day_range.end
            }
          },
          {
            primary_label: 'Today assigned', hint: 'New today with agent', quoted: false,
            count: ta, theme: 'today', icon: 'fa-user-check', filter_q: {
              'created_at_gteq' => day_range.begin, 'created_at_lteq' => day_range.end,
              'assigned_to_id_not_null' => '1'
            }
          },
          {
            primary_label: 'Today unassigned', hint: 'New today, no agent', quoted: false,
            count: tu, theme: 'future', icon: 'fa-user-times', filter_q: {
              'created_at_gteq' => day_range.begin, 'created_at_lteq' => day_range.end,
              'assigned_to_id_null' => '1'
            }
          }
        ]

        @leads_dash_source_cards = lead_source_cards(sources, counts, themes)
        @leads_dash_deal_status_cards =
          deal_statuses ? deal_status_breakdown_cards(deal_statuses, counts, themes) : deal_status_deal_json_fallback(base, themes)

        add_overall_counts(overall, base, conditions, counts, day_range, deal_statuses,
                           total: total, today: td, today_assigned: ta)
      end

      # Is the filter bar narrowing the list? Sorting alone is not a filter.
      def leads_filter_active?
        q = params[:q]
        q = q.to_unsafe_h if q.respond_to?(:to_unsafe_h)
        return false unless q.is_a?(Hash)

        q.except('s', :s).values.any? { |v| Array.wrap(v).any?(&:present?) }
      end

      # Sets card[:out_of] on every tile: the same count over `overall`.
      # Unfiltered, the page's own counts already are those.
      def add_overall_counts(overall, base, conditions, counts, day_range, deal_statuses, total:, today:, today_assigned:)
        if leads_filter_active?
          all_counts = count_leads_matching(overall, conditions)
          all_total = overall.count
          today_scope = overall.where(created_at: day_range)
          all_td = today_scope.count
          all_ta = today_scope.where.not(assigned_to_id: nil).count
        else
          all_counts, all_total, all_td, all_ta = counts, total, today, today_assigned
        end

        analytics = [all_total, all_counts[:dead], all_counts[:closed],
                     *CLIENT_TEMPERATURES.map { |t| all_counts[[:temperature, t[:slug]]] }]
        @leads_dash_analytics_cards.zip(analytics) { |card, n| card[:out_of] = n.to_i }
        @leads_dash_daily_cards.zip([all_td, all_ta, [all_td - all_ta, 0].max]) { |card, n| card[:out_of] = n.to_i }
        @leads_dash_source_cards.each { |card| card[:out_of] = all_counts[[:source, card[:source_id]]].to_i }

        if deal_statuses
          @leads_dash_deal_status_cards.each { |card| card[:out_of] = all_counts[[:deal, card[:deal_status_id]]].to_i }
        else
          src = leads_filter_active? ? overall : base
          all = json_breakdown_tiles(src, 'deal_status', nil, %w[all]).to_h { |t| [t[:title].to_s.upcase.tr('"', ''), t[:count]] }
          @leads_dash_deal_status_cards.each { |card| card[:out_of] = all[card[:primary_label]] || card[:count] }
        end
      end

      # How many leads of `base` match each condition, keyed as `conditions`
      # is, from one SELECT of SUM(CASE ...) columns.
      #
      # The counts these replace were COUNT(*) FROM (SELECT DISTINCT leads.*
      # ...): a full scan each, every one unpacking cms_data again for every
      # row. Here each lead's row is read once and its three cms_data keys are
      # unpacked once (TILE_COLUMNS, kept apart by NO_MERGE: merged back,
      # MySQL would unpack them again for every condition). The conditions
      # are written against those columns (tile_column).
      #
      # A lead still counts once when a filter joins another table (a ransack
      # condition on contacts, notes, ...), as DISTINCT did: the leads are
      # then taken by id first.
      TILE_TABLE = 'lead_tiles'
      TILE_COLUMNS = {
        'lead_status_id' => 'leads.lead_status_id',
        'client_status_id' => 'leads.client_status_id',
        'lead_source_id' => 'leads.lead_source_id',
        'cms_deal_status' => "JSON_UNQUOTE(JSON_EXTRACT(COALESCE(leads.cms_data, '{}'), '$.deal_status'))",
        'cms_client_status' => "JSON_UNQUOTE(JSON_EXTRACT(COALESCE(leads.cms_data, '{}'), '$.client_status'))",
        'cms_source' => "JSON_UNQUOTE(JSON_EXTRACT(COALESCE(leads.cms_data, '{}'), '$.source'))"
      }.freeze

      def count_leads_matching(base, conditions)
        return {} if conditions.empty?

        scope = base.reorder(nil)
        scope = Lead.unscoped.where(id: scope.select(:id)) if scope.to_sql.match?(/\bJOIN\b/i)
        rows = scope.select(*TILE_COLUMNS.map { |name, sql| Arel.sql("#{sql} AS #{name}") })
        columns = conditions.values.map { |sql| Arel.sql("COALESCE(SUM(CASE WHEN #{sql} THEN 1 ELSE 0 END), 0)") }
        values = Array.wrap(Lead.unscoped.optimizer_hints("NO_MERGE(#{TILE_TABLE})")
                                .from(rows, TILE_TABLE).pluck(*columns).first)
        conditions.keys.each_with_index.to_h { |key, i| [key, values[i].to_i] }
      end

      def count_leads_match_deal_slug(base, slug)
        count_leads_matching(base, slug => deal_slug_condition(slug))[slug]
      end

      # --- one SQL condition per tile, on count_leads_matching's columns ------

      def tile_column(name)
        "#{TILE_TABLE}.#{name}"
      end

      def deal_slug_condition(slug)
        ls_ids = LeadStatus.where('LOWER(title) = ?', slug).pluck(:id)
        any_of(Lead.sanitize_sql_array(["LOWER(#{tile_column('cms_deal_status')}) = ?", slug]),
               (Lead.sanitize_sql_array(["#{tile_column('lead_status_id')} IN (?)", ls_ids]) if ls_ids.any?))
      end

      def client_temperature_condition(slug, client_status_ids)
        any_of(Lead.sanitize_sql_array(["LOWER(TRIM(#{tile_column('cms_client_status')})) LIKE ?", "#{slug}%"]),
               (Lead.sanitize_sql_array(["#{tile_column('client_status_id')} IN (?)", client_status_ids]) if client_status_ids.any?))
      end

      def lead_source_condition(lead_source)
        raw = lead_source.title.to_s
        by_id = Lead.sanitize_sql_array(["#{tile_column('lead_source_id')} = ?", lead_source.id])
        json = tile_column('cms_source')
        if raw.casecmp('others').zero?
          any_of(Lead.sanitize_sql_array(["#{json} IS NULL OR #{json} = '' OR LOWER(#{json}) = ?", raw.downcase]), by_id)
        else
          any_of(by_id, Lead.sanitize_sql_array(["LOWER(#{json}) = ?", raw.downcase.strip]))
        end
      end

      def deal_label_condition(title)
        slug = title.to_s.downcase.strip
        ls = LeadStatus.find_by('LOWER(TRIM(title)) = ?', slug)
        any_of(Lead.sanitize_sql_array(["LOWER(#{tile_column('cms_deal_status')}) = ?", slug]),
               (Lead.sanitize_sql_array(["#{tile_column('lead_status_id')} = ?", ls.id]) if ls))
      end

      def any_of(*sqls)
        "(#{sqls.compact.map { |sql| "(#{sql})" }.join(' OR ')})"
      end

      # Hot / warm / cold is the lead's *client* status (client_status_id, shown
      # as "Client status"), not the deal status. Older leads only carry it in
      # cms_data['client_status'], so both are counted, as for dead/closed.
      CLIENT_TEMPERATURES = [
        { slug: 'hot',  label: 'Hot leads',  hint: 'Client status: hot',  theme: 'hot',  icon: 'fa-fire' },
        { slug: 'warm', label: 'Warm leads', hint: 'Client status: warm', theme: 'warm', icon: 'fa-temperature-half' },
        { slug: 'cold', label: 'Cold leads', hint: 'Client status: cold', theme: 'cold', icon: 'fa-snowflake' }
      ].freeze

      # Prefix match: tenants title these "Hot", "Hot Lead", "Hot lead", ...
      def client_temperature_cards(temperatures, counts)
        temperatures.map do |t, ids|
          {
            primary_label: t[:label], hint: t[:hint], quoted: false,
            count: counts[[:temperature, t[:slug]]], theme: t[:theme], icon: t[:icon],
            filter_q: ids.any? ? { 'client_status_id_in' => ids } : { 'cms_data_cont' => t[:slug] }
          }
        end
      end

      def json_breakdown_tiles(base, json_key, icon, themes)
        # reorder(nil): `base` is the caller's listing relation, which may carry an
        # ORDER BY on a row-level column (unassigned_leads sorts by leads.id). Under
        # MySQL's only_full_group_by that column is neither grouped nor aggregated,
        # so the GROUP BY below fails outright. The row order is meaningless for a
        # grouped count anyway — the tiles are re-sorted by count on the next line.
        raw = base.reorder(nil).group(Arel.sql(json_cms(json_key))).count
        cleaned = raw.reject { |k, _| k.blank? || k.to_s.strip.in?(['', '""', 'null']) }
        cleaned.sort_by { |_, v| -v }.each_with_index.map do |(title, count), i|
          t = title.to_s.strip
          {
            title: t,
            count: count,
            theme: themes[i % themes.length],
            icon: icon,
            filter_q: { 'cms_data_cont' => t }
          }
        end
      end

      def json_cms(key)
        "JSON_UNQUOTE(JSON_EXTRACT(COALESCE(leads.cms_data, '{}'), '$.#{key}'))"
      end

      def lead_source_cards(sources, counts, themes)
        sources.each_with_index.map do |src, idx|
          {
            primary_label: src.title.to_s.upcase.tr('"', ''),
            hint: 'SOURCE',
            quoted: true,
            count: counts[[:source, src.id]],
            source_id: src.id,
            theme: themes[idx % 4],
            icon: 'fa-bullhorn',
            filter_q: { 'lead_source_id_eq' => src.id }
          }
        end
      end

      def deal_status_breakdown_cards(deal_statuses, counts, themes)
        deal_statuses.each_with_index.map do |ls, idx|
          slug = ls.title.to_s.downcase.strip
          {
            primary_label: ls.title.upcase.tr('"', ''),
            hint: 'DEALS',
            quoted: true,
            count: counts[[:deal, ls.id]],
            deal_status_id: ls.id,
            theme: themes[idx % 4],
            icon: 'fa-chart-line',
            filter_q: build_deal_filter_q(ls, slug)
          }
        end
      end

      def deal_status_deal_json_fallback(base, themes)
        json_breakdown_tiles(base, 'deal_status', 'fa-chart-line', themes).map do |t|
          {
            primary_label: t[:title].to_s.upcase.tr('"', ''),
            hint: 'DEALS',
            quoted: true,
            count: t[:count],
            theme: t[:theme],
            icon: t[:icon],
            filter_q: t[:filter_q]
          }
        end
      end

      def build_deal_filter_q(ls, slug)
        return { 'cms_data_cont' => slug } unless ls

        { 'lead_status_id_eq' => ls.id }
      end
    end
  end
end
