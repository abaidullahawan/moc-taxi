class UserPermission < ApplicationRecord
	establish_connection "#{Rails.env}".to_sym
	belongs_to :user

	validates :module, uniqueness: { scope: :user_id }, on: :create
end
