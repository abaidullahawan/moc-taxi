class BackfillComplaintPermissions < ActiveRecord::Migration[6.1]
  def up
    return unless defined?(User) && defined?(UserPermission)

    # Users/permissions live on the primary connection
    User.establish_connection(Rails.env.to_sym)
    UserPermission.establish_connection(Rails.env.to_sym)

    User.find_each do |user|
      next if UserPermission.exists?(user_id: user.id, module: 'complaints')

      attrs = { module: 'complaints', user_id: user.id, is_hidden: false }

      if user.super_admin? || user.developer?
        UserPermission.create!(attrs.merge(can_create: true, can_read: true, can_update: true, can_delete: true))
      elsif user.admin?
        UserPermission.create!(attrs.merge(can_create: true, can_read: true, can_update: true, can_delete: false))
      elsif user.visitor?
        UserPermission.create!(attrs.merge(can_create: false, can_read: true, can_update: false, can_delete: false))
      else
        UserPermission.create!(attrs.merge(can_create: true, can_read: true, can_update: false, can_delete: false))
      end
    end
  end

  def down
    UserPermission.establish_connection(Rails.env.to_sym)
    UserPermission.where(module: 'complaints').delete_all
  end
end
