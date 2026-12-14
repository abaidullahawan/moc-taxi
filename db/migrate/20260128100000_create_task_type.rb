class CreateTaskType < ActiveRecord::Migration[6.1]
  def change
    create_table :task_types do |t|
      t.string :title
      t.string :code
      t.text :comment
      t.datetime :deleted_at

      t.timestamps
    end

    add_index :task_types, :deleted_at
  end
end


