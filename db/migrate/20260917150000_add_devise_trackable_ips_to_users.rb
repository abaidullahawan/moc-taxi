# Devise's :trackable writes four columns on each sign-in. The tenant `users`
# tables already carry sign_in_count, current_sign_in_at and last_sign_in_at --
# only the two IP columns were missing, so enabling the module raised
# NoMethodError: undefined method `current_sign_in_ip' on every login.
#
# Added rather than stubbed out: the listing's "Last sign-in" column is the
# reason trackable was turned on, and an audit trail of where a sign-in came
# from is worth the two columns.
class AddDeviseTrackableIpsToUsers < ActiveRecord::Migration[6.1]
  def change
    add_column :users, :current_sign_in_ip, :string unless column_exists?(:users, :current_sign_in_ip)
    add_column :users, :last_sign_in_ip,    :string unless column_exists?(:users, :last_sign_in_ip)
  end
end
