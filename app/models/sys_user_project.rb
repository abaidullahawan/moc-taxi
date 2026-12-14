class SysUserProject < ApplicationRecord
  belongs_to :project
  belongs_to :sys_user
end