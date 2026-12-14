# frozen_string_literal: true

module V2
  module Analytics
    # Month-scoped JSON for the lead show activity calendar (follow-ups + notes).
    class LeadActivityCalendarPayload
      def self.call(lead:, request_params:)
        new(lead: lead, request_params: request_params).call
      end

      def initialize(lead:, request_params:)
        @lead = lead
        @p = normalize_params(request_params)
      end

      def call
        calendar_year, calendar_month = coalesce_calendar_dates
        start_date = Date.new(calendar_year, calendar_month, 1)
        end_date = start_date.end_of_month
        tz = Time.zone
        range = start_date.in_time_zone(tz).beginning_of_day..end_date.in_time_zone(tz).end_of_day

        follow_ups = @lead.follow_ups.where(date: range).includes(:task_type, :assigned_user, :user).to_a
        notes = @lead.notes.where(created_at: range).includes(:assigned_user, :user).to_a

        fu_by_day = Hash.new { |h, k| h[k] = [] }
        follow_ups.each do |fu|
          next if fu.date.blank?

          key = fu.date.in_time_zone(tz).to_date.strftime('%Y-%m-%d')
          fu_by_day[key] << serialize_follow_up(fu, tz)
        end

        notes_by_day = Hash.new { |h, k| h[k] = [] }
        notes.each do |n|
          key = n.created_at.in_time_zone(tz).to_date.strftime('%Y-%m-%d')
          notes_by_day[key] << serialize_note(n, tz)
        end

        cal = {}
        (start_date..end_date).each do |d|
          key = d.strftime('%Y-%m-%d')
          fus = fu_by_day[key]
          ns = notes_by_day[key]
          entry = {
            follow_ups: fus.size,
            notes: ns.size
          }
          entry[:follow_ups_list] = fus if fus.any?
          entry[:notes_list] = ns if ns.any?
          cal[key] = entry
        end

        {
          meta: {
            calendar_year: calendar_year,
            calendar_month: calendar_month
          },
          calendar: cal
        }
      end

      private

      def normalize_params(request_params)
        raw = request_params.respond_to?(:to_unsafe_h) ? request_params.to_unsafe_h : request_params.to_h
        raw.with_indifferent_access
      end

      def coalesce_calendar_dates
        calendar_year = @p[:calendar_year].presence&.to_i || Time.current.year
        calendar_month = @p[:calendar_month].presence&.to_i || Time.current.month
        unless Date.valid_date?(calendar_year, calendar_month, 1)
          calendar_year = Time.current.year
          calendar_month = Time.current.month
        end
        [calendar_year, calendar_month]
      end

      def serialize_follow_up(fu, tz)
        dt = fu.date&.in_time_zone(tz)
        {
          id: fu.id,
          time: dt&.strftime('%H:%M'),
          date_label: dt&.strftime('%d %b %Y, %I:%M %p'),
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
          message: note.message.to_s.truncate(200),
          assigned_to: note.assigned_user&.name,
          by: note.user&.name
        }
      end
    end
  end
end
