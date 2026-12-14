# frozen_string_literal: true

module V2
  module Analytics
    # The CRM "Dangeours Zone" (/dangerous-zone): leads and follow-ups that need attention now.
    #
    # Each bucket is one relation (#scope). The tile counts it and the list
    # behind the tile pages through it, so the two cannot disagree.
    #
    # Stage matching is by lead_statuses title (tenant data, case folded).
    # "Open" means the lead is still in play: not Closed, Token or Dead.
    #
    # Time in a stage comes from PaperTrail: the latest Lead version whose
    # object_changes mentions lead_status_id (a create counts, since it sets the
    # first stage), falling back to the lead's created_at. updated_at would be
    # wrong — any edit to the lead (a phone number, a note) resets it.
    class CrmIcuPayload
      CLOSED_STAGES      = ['closed', 'token', 'dead'].freeze
      TOKEN_STAGES       = ['token'].freeze
      VISIT_STAGES       = ['visit'].freeze
      NO_RESPONSE_STAGES = ['power off', 'not reachable', 'not attended'].freeze

      CRITICAL_DAYS    = 60
      NO_RESPONSE_DAYS = 20
      OVERDUE_DAYS     = 30
      TOKEN_DAYS       = 3

      BUCKETS = {
        critical: {
          title: "Critical Leads (#{CRITICAL_DAYS}+ days)", subtitle: 'No site visit done',
          rule: "Open leads older than #{CRITICAL_DAYS} days with no completed visit",
          tone: :danger, kind: :leads, days: :age
        },
        no_response: {
          title: "No Response (#{NO_RESPONSE_DAYS}+ days)", subtitle: 'Lead not responding',
          rule: "Leads in Power Off, Not Reachable or Not Attended for #{NO_RESPONSE_DAYS}+ days",
          tone: :warning, kind: :leads, days: :in_stage
        },
        overdue: {
          title: "Overdue Follow-ups (#{OVERDUE_DAYS}+ days)", subtitle: 'Alert follow-up required',
          rule: "Open lead follow-ups dated more than #{OVERDUE_DAYS} days ago",
          tone: :danger, kind: :follow_ups, days: :overdue
        },
        no_task: {
          title: 'No Task Assigned', subtitle: 'Action required',
          rule: 'Open leads with no pending follow-up — nothing scheduled next',
          tone: :warning, kind: :leads, days: :age
        },
        expired_token: {
          title: "Expired Token (#{TOKEN_DAYS}+ days)", subtitle: 'Token renewal request',
          rule: "Leads at the Token stage for #{TOKEN_DAYS}+ days",
          tone: :danger, kind: :leads, days: :in_stage
        },
        pending: {
          title: 'Pending Actions', subtitle: 'Callbacks & schedule visit',
          rule: "Open call and visit follow-ups due today or overdue by up to #{OVERDUE_DAYS} days",
          tone: :accent, kind: :follow_ups, days: :overdue
        }
      }.freeze

      # When the latest stage change happened, per lead (see class comment).
      STAGE_SINCE_SQL = <<~SQL.squish
        COALESCE((SELECT MAX(v.created_at) FROM versions v
                  WHERE v.item_type = 'Lead' AND v.item_id = leads.id
                    AND v.object_changes LIKE '%lead_status_id%'), leads.created_at)
      SQL

      # user_ids: nil for the whole company, otherwise the people whose leads
      # and follow-ups count (a team, or one picked member).
      def initialize(user_ids:)
        @user_ids = user_ids
      end

      def counts
        BUCKETS.keys.index_with { |b| scope(b).count }
      end

      # Open leads in view — the denominator the lead tiles are read against.
      def open_leads_count
        open_leads.count
      end

      def scope(bucket)
        today = Time.zone.today

        case bucket.to_sym
        when :critical
          # Spelled out rather than where.not: `!=` drops the leads with no
          # stage at all, and those are the most neglected of the lot.
          open_leads.where('leads.lead_status_id IS NULL OR leads.lead_status_id NOT IN (?)', stage_ids(VISIT_STAGES))
                    .where('leads.created_at <= ?', CRITICAL_DAYS.days.ago)
                    .where("NOT EXISTS (#{visit_done_sql})")
        when :no_response
          leads.where(lead_status_id: stage_ids(NO_RESPONSE_STAGES))
               .where("#{STAGE_SINCE_SQL} <= ?", NO_RESPONSE_DAYS.days.ago)
        when :overdue
          open_follow_ups.where('follow_ups.date < ?', (today - OVERDUE_DAYS).beginning_of_day)
        when :no_task
          open_leads.where(<<~SQL.squish)
            NOT EXISTS (SELECT 1 FROM follow_ups f
                        WHERE f.followable_type = 'Lead' AND f.followable_id = leads.id
                          AND f.deleted_at IS NULL AND f.is_complete = 0)
          SQL
        when :expired_token
          leads.where(lead_status_id: stage_ids(TOKEN_STAGES))
               .where("#{STAGE_SINCE_SQL} <= ?", TOKEN_DAYS.days.ago)
        when :pending
          open_follow_ups.where(task_type_filter(%w[call visit]))
                         .where(date: (today - OVERDUE_DAYS).beginning_of_day..today.end_of_day)
        else
          raise ArgumentError, "unknown ICU bucket #{bucket}"
        end
      end

      # { lead_id => Time } for the given leads — "in stage since", for the
      # list's days column.
      def stage_since(lead_ids)
        return {} if lead_ids.empty?

        Lead.where(id: lead_ids).pluck(:id, Arel.sql(STAGE_SINCE_SQL)).to_h
      end

      private

      def leads
        rel = Lead.all
        @user_ids.nil? ? rel : rel.where(assigned_to_id: @user_ids)
      end

      def open_leads
        closed = stage_ids(CLOSED_STAGES)
        leads.where('leads.lead_status_id IS NULL OR leads.lead_status_id NOT IN (?)', closed)
      end

      # Lead follow-ups only: the ICU is about leads, and a follow-up on some
      # other record has no lead to open.
      def open_follow_ups
        rel = FollowUp.where(followable_type: 'Lead', is_complete: false)
        @user_ids.nil? ? rel : rel.where(assigned_to_id: @user_ids)
      end

      def visit_done_sql
        <<~SQL.squish
          SELECT 1 FROM follow_ups f
          WHERE f.followable_type = 'Lead' AND f.followable_id = leads.id
            AND f.deleted_at IS NULL AND f.is_complete = 1
            AND (#{task_type_sql('f', %w[visit])})
        SQL
      end

      # Task type matched on the task_types row OR the legacy free-text
      # follow_ups.task_type column; both are in use.
      def task_type_filter(words)
        task_type_sql('follow_ups', words)
      end

      def task_type_sql(table, words)
        ids = TaskType.where(words.map { 'LOWER(title) LIKE ?' }.join(' OR '), *words.map { |w| "%#{w}%" })
                      .pluck(:id).presence || [0]
        text = words.map { |w| "LOWER(#{table}.task_type) LIKE #{ActiveRecord::Base.connection.quote("%#{w}%")}" }.join(' OR ')
        "#{table}.task_type_id IN (#{ids.join(',')}) OR #{text}"
      end

      # [0] rather than [] when nothing matches, so the condition still reads
      # "no rows" instead of being dropped.
      def stage_ids(titles)
        @stage_titles ||= LeadStatus.pluck(:id, :title).to_h.transform_values { |t| t.to_s.strip.downcase }
        @stage_titles.select { |_, t| titles.include?(t) }.keys.presence || [0]
      end
    end
  end
end
