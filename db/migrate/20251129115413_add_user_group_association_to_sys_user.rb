class AddUserGroupAssociationToSysUser < ActiveRecord::Migration[6.1]
  def change
    add_reference :sys_users, :user_group, foreign_key: true
  end
end
