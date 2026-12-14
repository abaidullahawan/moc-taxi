class CreateSysUserProjects < ActiveRecord::Migration[6.1]
  def change
    create_table :sys_user_projects do |t|
      t.references :sys_user
      t.references :project

      t.timestamps
    end
  end
end
