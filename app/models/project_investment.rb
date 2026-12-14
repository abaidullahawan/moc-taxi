class ProjectInvestment < ApplicationRecord
  belongs_to :sys_user
  belongs_to :project
end