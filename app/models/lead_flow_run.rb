# One Facebook lead going through a LeadFlow: the Activity tab's history.
#
# Unique per (flow, leadgen_id), which is what stops Meta's webhook retries,
# a "Sync missed leads" run and a manual retry from creating the same lead
# twice: FacebookLeadJob claims the row first and skips one already done.
#
#   queued   waiting for FacebookLeadJob
#   created  a new CRM lead was made
#   updated  the phone/email matched an existing lead, which was updated
#   failed   see error; Retry on the Activity tab runs it again
class LeadFlowRun < ApplicationRecord
  establish_connection Rails.env.to_sym

  STATUSES = %w[queued created updated failed].freeze
  DONE = %w[created updated].freeze

  belongs_to :lead_flow

  validates :leadgen_id, :company, presence: true
  validates :status, inclusion: { in: STATUSES }

  scope :recent, -> { order(created_at: :desc) }

  def done?
    DONE.include?(status)
  end
end
