class Project < ApplicationRecord
  has_many :project_expenses
  has_many :project_investments
  
  has_many :sys_user_projects, dependent: :destroy
  has_many :sys_users, through: :sys_user_projects
end