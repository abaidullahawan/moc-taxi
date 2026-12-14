class UserGroup < ApplicationRecord
    acts_as_paranoid
    has_paper_trail ignore: [:updated_at]
    has_many :sys_users
end
