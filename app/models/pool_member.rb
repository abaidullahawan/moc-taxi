# frozen_string_literal: true

# Join model linking a Pool to a team member (User).
class PoolMember < ApplicationRecord
  belongs_to :pool
  belongs_to :user

  validates :user_id, uniqueness: { scope: :pool_id, message: 'is already a member of this pool' }
end
