# frozen_string_literal: true

# CRM Dashboard Helper
module CrmDashboardHelper
  def performance_indicator(closed_deals, total_deals)
    return 0 if total_deals.zero?
    ((closed_deals.to_f / total_deals) * 100).round(2)
  end

  def lead_status_class(status)
    case status&.downcase
    when 'hot'
      'badge-danger'
    when 'medium'
      'badge-warning'
    when 'cold'
      'badge-info'
    else
      'badge-secondary'
    end
  end

  def can_assign_leads?
    current_user.admin? || current_user.super_admin?
  end

  def dashboard_metrics_for_role(role)
    case role
    when :super_admin, :admin
      {
        total_leads: SysUser.where(for_crms: [true, false]).count,
        dead_leads: SysUser.where(for_crms: [true, false])
                           .where("cms_data->'$.deal_status' = ?", 'dead').count,
        closed_leads: SysUser.where(for_crms: [true, false])
                             .where("cms_data->'$.deal_status' = ?", 'closed').count
      }
    when :staff
      {
        total_leads: SysUser.where(for_crms: [true, false], credit_status: current_user.id).count,
        dead_leads: SysUser.where(for_crms: [true, false], credit_status: current_user.id)
                           .where("cms_data->'$.deal_status' = ?", 'dead').count,
        closed_leads: SysUser.where(for_crms: [true, false], credit_status: current_user.id)
                              .where("cms_data->'$.deal_status' = ?", 'closed').count
      }
    else
      {}
    end
  end

  def staff_performance_calculation(staff_id)
    assigned_leads = SysUser.where(for_crms: [true, false], credit_status: staff_id)
    total_assigned = assigned_leads.count
    active_leads = assigned_leads.where("cms_data->'$.deal_status' != ? AND cms_data->'$.deal_status' != ?", 'closed', 'dead').count
    deal_leads = assigned_leads.where("cms_data->'$.deal_status' = ?", 'in process').count
    closed_deals = assigned_leads.where("cms_data->'$.deal_status' = ?", 'closed').count
    performance = performance_indicator(closed_deals, total_assigned)

    {
      total_assigned: total_assigned,
      active_leads: active_leads,
      deal_leads: deal_leads,
      closed_deals: closed_deals,
      performance: performance
    }
  end

  def get_color_for_kpi(color_class)
    case color_class.to_s
    when 'success', 'green'
      '#0bda51'
    when 'warning', 'yellow'
      '#e4d00a'
    when 'danger', 'red'
      '#ff6961'
    when 'info', 'blue'
      '#17a2b8'
    when 'primary'
      '#007bff'
    else
      '#6c757d'
    end
  end

  # Background only — show the numeric label beside the bar with .text-dark (see views).
  def get_performance_color_class(percentage)
    p = [[percentage.to_f, 100].min, 0].max
    case p
    when 0...31
      'bg-danger'
    when 31...61
      'bg-warning'
    when 61...81
      'bg-info'
    when 81..100
      'bg-success'
    else
      'bg-secondary'
    end
  end

  def performance_progress_width_style(pct)
    w = [[pct.to_f, 100].min, 0].max
    "width: #{w}%;"
  end
end


