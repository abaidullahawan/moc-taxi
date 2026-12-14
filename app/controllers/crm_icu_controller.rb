# frozen_string_literal: true

# CRM Dangerous Zone (/dangerous-zone): the leads and follow-ups that need attention now, as six
# tiles, each opening the list it counts (/dangerous-zone/:bucket).
#
# Figures and lists come from V2::Analytics::CrmIcuPayload; visibility and the
# member picker from CrmTeamVisibility, the same rules as CRM Summary's Team
# Performance tab.
class CrmIcuController < ApplicationController
  include CrmTeamVisibility

  def index
    load_member_filter
    payload = icu_payload
    @counts = payload.counts
    @open_leads = payload.open_leads_count

    render 'crm_icu/index'
  end

  def show
    @bucket = params[:bucket].to_s.to_sym
    @meta = V2::Analytics::CrmIcuPayload::BUCKETS[@bucket]
    return redirect_to(crm_icu_path, alert: 'Unknown ICU list.') unless @meta

    load_member_filter
    payload = icu_payload
    rel = payload.scope(@bucket)
    @total = rel.count

    if @meta[:kind] == :leads
      # Longest-waiting first: oldest lead, or longest in its stage.
      order = @meta[:days] == :in_stage ? Arel.sql("#{V2::Analytics::CrmIcuPayload::STAGE_SINCE_SQL} ASC") : { created_at: :asc }
      @records = rel.includes(:assigned_user, :lead_status, :lead_source, :contact)
                    .order(order).page(params[:page]).per(50)
      @days = lead_days(payload)
      @days_label = @meta[:days] == :in_stage ? 'In stage' : 'Age'
    else
      @records = rel.includes(:assigned_user, :task_type, :followable)
                    .order(date: :asc).page(params[:page]).per(50)
      today = Time.zone.today
      @days = @records.to_h { |f| [f.id, f.date ? [(today - f.date.to_date).to_i, 0].max : nil] }
      @days_label = 'Overdue'
    end

    render 'crm_icu/show'
  end

  private

  def load_member_filter
    @roster = team_roster
    @member = params[:member].to_i
    @member = nil unless @roster.key?(@member)
    # A hand-picked group (members[]), as User Performance links here with.
    @members = @member ? [] : Array(params[:members]).map(&:to_i).uniq.select { |id| @roster.key?(id) }
  end

  # The picked member, kept on every link so a tile's list and the way back
  # stay on the same person.
  def icu_filter_params(extra = {})
    { member: @member, members: @members.presence }.merge(extra).compact
  end
  helper_method :icu_filter_params

  # nil = the whole company (admin tier, no member picked).
  def icu_payload
    ids =
      if @member then [@member]
      elsif @members.any? then @members
      elsif team_admin_tier? then nil
      else @roster.keys
      end
    V2::Analytics::CrmIcuPayload.new(user_ids: ids)
  end

  def lead_days(payload)
    today = Time.zone.today
    since =
      if @meta[:days] == :in_stage
        payload.stage_since(@records.map(&:id))
      else
        @records.to_h { |l| [l.id, l.created_at] }
      end
    since.transform_values { |t| t ? (today - t.to_date).to_i : nil }
  end
end
