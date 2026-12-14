module ComplaintsHelper
  # The complaints screens run on the Bootstrap-free shell (see
  # ApplicationController::TAILWIND_CRM_ACTIONS), where Bootstrap's .badge is
  # not defined — these emit the .crm-pill the other CRM lists use.
  def complaint_status_badge(status)
    tone = case status.to_s
           when 'open'        then 'info'
           when 'in_progress' then 'warn'
           when 'resolved'    then 'ok'
           when 'closed'      then 'off'
           else 'off'
           end
    content_tag(:span, status.to_s.humanize, class: "crm-pill crm-pill--#{tone}")
  end

  def complaint_priority_badge(priority)
    tone = case priority.to_s
           when 'low'    then 'off'
           when 'medium' then 'warn'
           when 'high'   then 'danger'
           when 'urgent' then 'urgent'
           else 'off'
           end
    content_tag(:span, priority.to_s.humanize, class: "crm-pill crm-pill--#{tone}")
  end

  def complaint_manager?
    current_user&.developer? || current_user&.super_admin?
  end

  def complaint_developer?
    current_user&.developer?
  end

  # Prefer PosSetting#name from the tenant settings (not company_type like "batha").
  def complaint_company_name(company_type)
    type = company_type.to_s.strip
    return '—' if type.blank?

    current_type = RequestStore.store[:company_type].to_s
    if type == current_type && @pos_setting.present?
      return @pos_setting.name.presence || @pos_setting.display_name.presence || type.titleize
    end

    Rails.cache.fetch(["complaint_company_name", Rails.env, type], expires_in: 30.minutes) do
      fetch_pos_setting_name_for_company(type) || type.titleize
    end
  end

  private

  def fetch_pos_setting_name_for_company(company_type)
    config_key = "#{Rails.env}_#{company_type}"
    cfg = Rails.configuration.database_configuration[config_key]
    return nil unless cfg.is_a?(Hash)

    client = Mysql2::Client.new(
      host: cfg['host'].presence || 'localhost',
      username: cfg['username'],
      password: cfg['password'],
      database: cfg['database'],
      encoding: cfg['encoding'].presence || 'utf8mb4'
    )
    row = client.query('SELECT name, display_name FROM pos_settings LIMIT 1').first
    row && (row['name'].presence || row['display_name'].presence)
  rescue StandardError
    nil
  ensure
    client&.close
  end
end
