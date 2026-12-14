# A monthly KPI target for the CRM Summary's Team Performance tab.
#
# user_id nil is the tenant-wide team target. crm_minutes is a per-person
# DAILY figure (minutes of active CRM time a day); every other KPI is a count
# for the whole month, prorated by V2::Analytics::CrmTeamPerformancePayload
# when the selected range covers part of a month.
class CrmTarget < ApplicationRecord
  KPIS = {
    'crm_minutes'     => { label: 'CRM Time',         daily: true },
    'raw_leads'       => { label: 'Raw Leads' },
    'dialled'         => { label: 'Dialled Numbers' },
    'qualified_calls' => { label: 'Qualified Calls' },
    'visit_set'       => { label: 'Visit Set' },
    'visit_done'      => { label: 'Visit Done' },
    'sale'            => { label: 'Sale' }
  }.freeze

  belongs_to :user, optional: true

  validates :kpi, inclusion: { in: KPIS.keys }
  validates :month, presence: true
  validates :value, numericality: { greater_than_or_equal_to: 0 }

  before_validation { self.month = month.beginning_of_month if month }

  # Tenants migrate one at a time (each has its own database), so this table
  # can be absent on one tenant while the code is live. Callers check this and
  # treat a missing table as "no targets set" rather than raising.
  def self.available?
    table_exists?
  rescue ActiveRecord::StatementInvalid
    false
  end
end
