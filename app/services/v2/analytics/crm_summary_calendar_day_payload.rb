# frozen_string_literal: true

module V2
  module Analytics
    # Follow-ups and notes for one day, scoped to V2 leads the user can see.
    # Serialization aligns with LeadActivityCalendarPayload, plus lead name.
    class CrmSummaryCalendarDayPayload
      def self.call(lead_scope:, request_params:)
        new(lead_scope: lead_scope, request_params: request_params).call
      end

      def initialize(lead_scope:, request_params:)
        @lead_scope = lead_scope
        @p = normalize_params(request_params)
      end

      def call
        tz = Time.zone
        day = coalesce_date
        range = day.in_time_zone(tz).all_day
        lead_sub = @lead_scope.unscope(:order).reselect(:id)

        unless @lead_scope.unscope(:order).exists?
          return {
            meta: { date: day.strftime('%Y-%m-%d') },
            followups: [],
            notes: []
          }
        end

        follow_ups = FollowUp.where(followable_type: 'Lead', followable_id: lead_sub)
          .where(date: range)
          .includes(:task_type, :assigned_user, :user, :followable)
          .order(:date)

        notes = Note.where(notable_type: 'Lead', notable_id: lead_sub)
          .where(created_at: range)
          .includes(:assigned_user, :user, :notable)
          .order(:created_at)

        {
          meta: { date: day.strftime('%Y-%m-%d') },
          followups: follow_ups.map { |fu| serialize_follow_up(fu, tz) },
          notes: notes.map { |n| serialize_note(n, tz) }
        }
      end

      private

      def normalize_params(request_params)
        raw = if request_params.respond_to?(:to_unsafe_h)
                request_params.to_unsafe_h
              else
                request_params.to_h
              end
        raw.with_indifferent_access
      end

      def coalesce_date
        raw = @p[:date].presence
        if raw.present?
          Date.parse(raw.to_s)
        else
          Time.zone.today
        end
      rescue ArgumentError, TypeError
        Time.zone.today
      end

      def lead_name_for_followable(fu)
        return nil unless fu.followable_type == 'Lead'

        fu.followable.try(:name)
      end

      def lead_name_for_notable(note)
        return nil unless note.notable_type == 'Lead'

        note.notable.try(:name)
      end

      def serialize_follow_up(fu, tz)
        dt = fu.date&.in_time_zone(tz)
        {
          id: fu.id,
          time: dt&.strftime('%H:%M'),
          date_label: dt&.strftime('%d %b %Y, %I:%M %p'),
          lead_name: lead_name_for_followable(fu),
          task_type: fu.task_type&.title,
          comment: fu.comment.to_s.truncate(200),
          priority: fu.priority,
          is_complete: fu.is_complete,
          assigned_to: fu.assigned_user&.name
        }
      end

      def serialize_note(note, tz)
        dt = note.created_at.in_time_zone(tz)
        {
          id: note.id,
          time: dt.strftime('%I:%M %p'),
          date_label: dt.strftime('%d %b %Y, %I:%M %p'),
          lead_name: lead_name_for_notable(note),
          message: note.message.to_s.truncate(200),
          assigned_to: note.assigned_user&.name,
          by: note.user&.name
        }
      end
    end
  end
end
