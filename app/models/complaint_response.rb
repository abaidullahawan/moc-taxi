# Developer replies on a complaint. Stored on the CENTRAL database
# alongside Complaint so all tenants share one response history.
class ComplaintResponse < ApplicationRecord
  establish_connection "#{Rails.env}".to_sym

  acts_as_paranoid

  belongs_to :complaint
  belongs_to :user

  validates :body, presence: true
end
