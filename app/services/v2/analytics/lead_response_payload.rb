# frozen_string_literal: true

module V2
  module Analytics
    # CRM Summary > Lead Response (CrmSummaryController#lead_response): how
    # fast agents answer the leads handed to them, and which leads went
    # unanswered by one person after another.
    #
    # Built on LeadAssignment rows ASSIGNED in the range. Only rows that had a
    # deadline (routing on, lead qualified) are "routed" and count towards
    # response rates; a hand-off with no clock cannot be missed.
    #
    # Every figure is computed here from the filters in the query string; the
    # page never filters client-side.
    class LeadResponsePayload
      VIEWS = {
        'missed' => 'Not responded at least once',
        'escalated' => 'Nobody responded',
        'all' => 'All routed leads'
      }.freeze

      attr_reader :range, :member, :view, :settings

      def initialize(range:, member: nil, view: 'missed', settings: LeadRoutingSettings.current)
        @range = range
        @member = member
        @view = VIEWS.key?(view) ? view : 'missed'
        @settings = settings
      end

      def rows
        @rows ||= begin
          rel = LeadAssignment.where(assigned_at: range.first.beginning_of_day..range.last.end_of_day)
          member ? rel.where(user_id: member) : rel
        end
      end

      def routed
        rows.timed
      end

      def kpis
        @kpis ||= begin
          data = routed.pluck(:outcome, :assigned_at, :due_at, :responded_at)
          responded = data.select { |o, *| o == 'responded' }
          on_time = responded.count { |_, _, due, at| at <= due }
          missed = data.count { |o, *| %w[timed_out escalated].include?(o) }
          closed = responded.size + missed
          {
            routed: data.size,
            responded: responded.size,
            on_time: on_time,
            missed: missed,
            escalated: data.count { |o, *| o == 'escalated' },
            waiting: LeadAssignment.waiting.timed.then { |r| member ? r.where(user_id: member) : r }.count,
            bounced_leads: routed.missed.distinct.count(:lead_id),
            response_rate: closed.positive? ? (on_time * 100.0 / closed).round : nil,
            avg_response: average(responded.map { |_, from, _, to| settings.office_seconds_between(from, to) })
          }
        end
      end

      # One row per agent who was handed routed leads in the range.
      def agents
        @agents ||= begin
          data = routed.pluck(:user_id, :outcome, :assigned_at, :due_at, :responded_at)
          names = User.with_deleted.where(id: data.map(&:first).uniq).pluck(:id, :name).to_h
          data.group_by(&:first).map do |uid, list|
            responded = list.select { |_, o, *| o == 'responded' }
            on_time = responded.count { |_, _, _, due, at| at <= due }
            missed = list.count { |_, o, *| %w[timed_out escalated].include?(o) }
            closed = responded.size + missed
            {
              id: uid,
              name: names[uid] || "User ##{uid}",
              routed: list.size,
              responded: responded.size,
              on_time: on_time,
              missed: missed,
              waiting: list.count { |_, o, *| o == 'open' },
              rate: closed.positive? ? (on_time * 100.0 / closed).round : nil,
              avg_response: average(responded.map { |_, _, from, _, to| settings.office_seconds_between(from, to) })
            }
          end.sort_by { |a| [-a[:missed], a[:name].to_s.downcase] }
        end
      end

      # Lead ids for the leads list, worst first: most missed hand-offs, then
      # the most recent. Paged by the controller.
      def lead_ids
        @lead_ids ||= begin
          base = routed
          base = case view
                 when 'missed' then base.where(lead_id: routed.missed.select(:lead_id))
                 when 'escalated' then base.where(lead_id: routed.where(outcome: 'escalated').select(:lead_id))
                 else base
                 end
          base.group(:lead_id)
              .order(Arel.sql("SUM(CASE WHEN outcome IN ('timed_out','escalated') THEN 1 ELSE 0 END) DESC, MAX(assigned_at) DESC"))
              .pluck(:lead_id)
        end
      end

      # The full story of each listed lead: every hand-off in the range, in
      # order, with names. { lead_id => { lead:, steps: [...] } }
      def timelines(ids)
        steps = LeadAssignment.where(lead_id: ids, assigned_at: range.first.beginning_of_day..range.last.end_of_day)
                              .order(:id).to_a
        users = User.with_deleted.where(id: steps.flat_map { |s| [s.user_id, s.assigned_by_id] }.compact.uniq)
                    .pluck(:id, :name).to_h
        leads = Lead.with_deleted.where(id: ids).includes(:lead_project, :lead_status, :contact).index_by(&:id)

        ids.filter_map do |id|
          lead = leads[id]
          next unless lead

          list = steps.select { |s| s.lead_id == id }
          {
            lead: lead,
            holder: users[lead.assigned_to_id] || User.with_deleted.find_by(id: lead.assigned_to_id)&.name,
            missed: list.count { |s| %w[timed_out escalated].include?(s.outcome) },
            escalated: list.last&.outcome == 'escalated',
            steps: list.map { |s| step(s, users) }
          }
        end
      end

      # Hand-offs waiting on a response right now, soonest deadline first.
      def waiting_now(limit = 50)
        rel = LeadAssignment.waiting.timed.order(:due_at)
        rel = rel.where(user_id: member) if member
        list = rel.limit(limit).to_a
        users = User.with_deleted.where(id: list.map(&:user_id).uniq).pluck(:id, :name).to_h
        leads = Lead.with_deleted.where(id: list.map(&:lead_id)).pluck(:id, :name).to_h
        list.map do |s|
          { row: s, lead_id: s.lead_id, lead_name: leads[s.lead_id], agent: users[s.user_id] || "User ##{s.user_id}" }
        end
      end

      private

      def step(row, users)
        {
          row: row,
          agent: users[row.user_id] || "User ##{row.user_id}",
          by: row.assigned_by_id && users[row.assigned_by_id],
          response_seconds: row.responded_at && settings.office_seconds_between(row.assigned_at, row.responded_at)
        }
      end

      def average(seconds)
        return nil if seconds.empty?

        (seconds.sum / seconds.size.to_f).round
      end
    end
  end
end
