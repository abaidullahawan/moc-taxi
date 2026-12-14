# app/controllers/v2/concerns/leads.rb
module V2
  module Concerns
    module Leads
      extend ActiveSupport::Concern

      # Leads analytics.
      #
      # This used to be `.group(:name).count` — grouping by the CLIENT'S NAME,
      # which is very close to a primary key: 13,425 leads span 12,037 distinct
      # names. That produced one bar per person, almost all of height 1, and the
      # bar chart sizes itself at `labels.length * 38`px — a 5,320px wall of
      # near-identical bars that answered no question anyone would ask.
      #
      # Group by the dimensions that actually have a small, meaningful domain.
      # Measured on this tenant: source 8, status 10, project 12, agent 19 —
      # every one of them fits on a screen and says something about the funnel.
      #
      # `by_source` stays the headline series (the one the bar/pie/donut/radial
      # cluster draws) because acquisition channel is the question this report
      # is named for; the rest ride along in @model_extras for the breakdown
      # cards.
      def default_leads_report(model_name, ransack_object)
        scope = ransack_object.result

        @model_extras = {
          by_status:  grouped_lead_counts(scope, :lead_status,  "lead_statuses"),
          by_project: grouped_lead_counts(scope, :lead_project, "lead_projects"),
          by_agent:   leads_by_agent(scope),
          over_time:  leads_over_time(scope)
        }

        @model_headline = "By lead source"
        @model_details  = grouped_lead_counts(scope, :lead_source, "lead_sources")
      end

      private

      # Counts for one belongs_to dimension, keyed by the association's title.
      #
      # LEFT OUTER JOIN, not the default inner join: 26 leads on this tenant have
      # a NULL or dangling lead_source_id, and an inner join drops them from the
      # chart while the table total still counts them — the two then disagree and
      # neither is wrong-looking enough to notice. They land under "Unassigned".
      def grouped_lead_counts(scope, association, table)
        scope
          .left_outer_joins(association)
          .group(Arel.sql("COALESCE(#{table}.title, 'Unassigned')"))
          .order(Arel.sql("COUNT(*) DESC"))
          .count
      rescue StandardError
        {}
      end

      # Agents are Users, joined on assigned_to_id rather than a same-named
      # association, so it cannot share grouped_lead_counts above.
      def leads_by_agent(scope)
        scope
          .left_outer_joins(:assigned_user)
          .group(Arel.sql("COALESCE(users.name, 'Unassigned')"))
          .order(Arel.sql("COUNT(*) DESC"))
          .count
      rescue StandardError
        {}
      end

      # Monthly volume, oldest → newest, so the trend reads left to right.
      # Keyed "YYYY-MM" (sortable as a string, unlike "Sep 2026").
      def leads_over_time(scope)
        scope
          .group(Arel.sql("DATE_FORMAT(leads.created_at, '%Y-%m')"))
          .order(Arel.sql("DATE_FORMAT(leads.created_at, '%Y-%m') ASC"))
          .count
      rescue StandardError
        {}
      end
    end
  end
end
