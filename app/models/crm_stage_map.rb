# frozen_string_literal: true

# Which of THIS company's own deal statuses (lead_statuses) and task types
# play each role the CRM performance figures are built on.
#
# The figures used to match hard-coded real-estate titles: Sale = a status
# titled "Closed", Token = "Token", Dead = "Dead", Visit = a task type
# containing "visit". Companies name their stages differently — EWS closes a
# deal as "Converted" and loses one as "Lost" — so their sales and lost leads
# were never counted, and KPIs a company does not use at all (no Token stage)
# showed as permanent zeros.
#
# Now each company maps its own statuses to the roles (CRM Summary > Team >
# Stage mapping, CrmSummaryController#stages). Until it does, every role
# falls back to matching the usual titles below, so a company that names its
# stages the usual way sees no change.
#
# Stored in the tenant's pos_settings.extra_settings['crm_stage_map'] as
#   { "sale" => [status ids], "token" => [...], "dead" => [...],
#     "visit" => [...], "new" => [...], "visit_task" => [task_type ids] }
# A role whose key is present but empty means "this company has none" — the
# KPIs built on it are hidden rather than shown as zero.
#
# Used by CrmTeamPerformancePayload (Team Performance tab, User Performance,
# the daily user-performance email) and, for labels, CrmTeamPerformanceHelper.
class CrmStageMap
  SETTINGS_KEY = 'crm_stage_map'

  # Status roles, in the order the settings page lists them. `match` is the
  # fallback: case-folded status titles that take the role until the company
  # maps it.
  STAGE_ROLES = {
    'sale'  => { label: 'Sale',  hint: 'The deal is won. Leads in these stages count as sales.',
                 match: %w[closed converted won sold sale] },
    'token' => { label: 'Token', hint: 'A deposit or booking taken before the sale.',
                 match: %w[token booking booked deposit] },
    'visit' => { label: 'Visit', hint: 'The client has visited, but not bought yet.',
                 match: %w[visit visited] },
    'dead'  => { label: 'Dead',  hint: 'Lost or no longer pursued.',
                 match: %w[dead lost] },
    'new'   => { label: 'New',   hint: 'Not contacted yet.',
                 match: ['new lead', 'new'] }
  }.freeze

  TASK_ROLE = 'visit_task'

  def self.current
    new(PosSetting.last)
  end

  def initialize(pos_setting)
    @pos_setting = pos_setting
    settings = pos_setting&.extra_settings
    settings = {} unless settings.is_a?(Hash)
    saved = settings[SETTINGS_KEY]
    @saved = saved.is_a?(Hash) ? saved.transform_keys(&:to_s) : {}
  end

  # Has this company saved a mapping (any role)?
  def configured?
    @saved.any?
  end

  def saved?(role)
    @saved.key?(role.to_s)
  end

  # [[id, title]] of the company's deal statuses, in their configured order.
  def statuses
    @statuses ||= LeadStatus.order(:position, :id).pluck(:id, :title)
  rescue ActiveRecord::StatementInvalid
    @statuses = LeadStatus.order(:id).pluck(:id, :title)
  end

  def task_types
    @task_types ||= TaskType.order(:id).pluck(:id, :title)
  end

  # Status ids playing `role` (saved, else matched by title).
  def stage_ids(role)
    role = role.to_s
    @stage_ids ||= {}
    @stage_ids[role] ||=
      if saved?(role)
        known = statuses.map(&:first)
        Array(@saved[role]).map(&:to_i) & known
      else
        match = STAGE_ROLES.fetch(role)[:match]
        statuses.select { |_, title| match.include?(title.to_s.strip.downcase) }.map(&:first)
      end
  end

  # Task type ids that make a follow-up a visit.
  def visit_task_ids
    @visit_task_ids ||=
      if saved?(TASK_ROLE)
        Array(@saved[TASK_ROLE]).map(&:to_i) & task_types.map(&:first)
      else
        task_types.select { |_, title| title.to_s.downcase.include?('visit') }.map(&:first)
      end
  end

  # Only the fallback also counts the legacy free-text follow_ups.task_type
  # column; once a company picks its visit task types, those are the rule.
  def match_free_text_visits?
    !saved?(TASK_ROLE)
  end

  # status id => role, for classifying leads (Lead outcome).
  def role_of(status_id)
    @role_of ||= STAGE_ROLES.keys.each_with_object({}) do |role, h|
      stage_ids(role).each { |id| h[id] ||= role }
    end
    @role_of[status_id]
  end

  # --- labels -----------------------------------------------------------------

  def stage_titles(role)
    ids = stage_ids(role)
    statuses.select { |id, _| ids.include?(id) }.map { |_, t| t.to_s.strip.titleize }
  end

  def visit_task_titles
    ids = visit_task_ids
    task_types.select { |id, _| ids.include?(id) }.map { |_, t| t.to_s.strip.titleize }
  end

  # "Closed", "Converted or Won", or the role's own name when none is mapped.
  def describe(role)
    words = role.to_s == TASK_ROLE ? visit_task_titles : stage_titles(role)
    return STAGE_ROLES.dig(role.to_s, :label) || 'Visit' if words.empty?

    words.size <= 2 ? words.join(' or ') : "#{words.first(2).join(', ')} or #{words.size - 2} more"
  end

  # The noun a KPI is named with: the company's own word when it uses exactly
  # one (a "Booking" stage makes the Token KPI "Booking"), else the generic one.
  def token_word
    single(stage_titles('token')) || 'Token'
  end

  def visit_word
    single(visit_task_titles) || 'Visit'
  end

  # KPIs that cannot mean anything for this company are hidden, not zero.
  def uses?(kpi)
    case kpi.to_sym
    when :token then stage_ids('token').any?
    when :sale then stage_ids('sale').any?
    when :dead_leads then stage_ids('dead').any?
    when :visit_set, :visit_done then visit_task_ids.any? || match_free_text_visits?
    else true
    end
  end

  # Persist a mapping posted from the settings page: { role => [ids] }.
  def self.save!(pos_setting, mapping)
    clean = (STAGE_ROLES.keys + [TASK_ROLE]).to_h do |role|
      [role, Array(mapping[role]).reject(&:blank?).map(&:to_i).uniq]
    end
    settings = pos_setting.extra_settings.is_a?(Hash) ? pos_setting.extra_settings.dup : {}
    settings[SETTINGS_KEY] = clean
    pos_setting.update!(extra_settings: settings)
  end

  def self.reset!(pos_setting)
    settings = pos_setting.extra_settings.is_a?(Hash) ? pos_setting.extra_settings.dup : {}
    settings.delete(SETTINGS_KEY)
    pos_setting.update!(extra_settings: settings)
  end

  private

  def single(words)
    words.size == 1 ? words.first : nil
  end
end
