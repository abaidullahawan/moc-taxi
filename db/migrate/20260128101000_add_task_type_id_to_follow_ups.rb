class AddTaskTypeIdToFollowUps < ActiveRecord::Migration[6.1]
  def change
    add_reference :follow_ups, :task_type, foreign_key: true, null: true
  end
end


