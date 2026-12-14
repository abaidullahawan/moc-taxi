class SubmittedByAndSoldByInSysUsers < ActiveRecord::Migration[6.1]
  def change
    add_column :sys_users, :sold_by, :string
    add_column :sys_users, :submitted_by, :string
  end
end
