# frozen_string_literal: true

module V2
  module Analytics
    # Today's follow-ups for leads in scope (same as dashboard), for the summary sidebar table.
    # Loaded via GET /v2/:pos_type/crm_summary/today_followups.json — not embedded in the dashboard JSON so the
    # main chart payload stays fast.
    class CrmSummaryTodayFollowupsPayload
      MAX_ROWS = 100

      def self.call(lead_scope:)
        new(lead_scope: lead_scope).call
      end

      def initialize(lead_scope:)
        @scope = lead_scope.unscope(:order)
      end

      def call
        return { followups: [] } if @scope.none?

        sub = @scope.reselect(:id)
        day = Time.zone.today.all_day
        rel = FollowUp.where(followable_type: 'Lead', followable_id: sub)
          .where.not(date: nil)
          .where(date: day)
          .preload(:followable, :task_type)
          .order(:date, :id)
          .limit(MAX_ROWS)

        { followups: rel.map { |fu| serialize(fu) } }
      end

      private

      def serialize(fu)
        lead = fu.followable
        lead_name =
          if lead.is_a?(Lead)
            lead.name.to_s.presence
          end
        lead_name = "Lead ##{fu.followable_id}" if lead_name.blank?

        task = fu.task_type&.title.to_s.presence
        task = fu.comment.to_s.strip.truncate(80) if task.blank?
        task = I18n.t('v2crm_summary.followups.default_task') if task.blank?

        {
          lead_name: lead_name,
          task: task,
          status: status_for(fu),
          priority: fu.try(:priority).to_s.capitalize
        }
      end

      def status_for(fu)
        if fu.is_complete
          { key: 'done', label: I18n.t('v2crm_summary.followups.status.done'), badge: 'success' }
        elsif fu.date.present? && fu.date < Time.current
          { key: 'missed', label: I18n.t('v2crm_summary.followups.status.missed'), badge: 'danger' }
        else
          { key: 'pending', label: I18n.t('v2crm_summary.followups.status.pending'), badge: 'warning' }
        end
      end
    end
  end
end
