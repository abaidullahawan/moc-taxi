class CreateCallLogs < ActiveRecord::Migration[6.1]
  def change
    create_table :call_logs do |t|
      t.string   :caller_name
      t.string   :phone_number
      t.integer  :call_type, default: 0
      t.integer  :duration
      t.text     :notes
      t.datetime :called_at
      t.integer :user_id
      t.integer :sys_user_id
      t.datetime :deleted_at
      t.timestamps
    end
    add_index :call_logs, :deleted_at
    add_index :call_logs, :phone_number
    add_index :call_logs, :called_at
    add_index :call_logs, :user_id
    add_index :call_logs, :sys_user_id
    add_foreign_key :call_logs, :users
    add_foreign_key :call_logs, :sys_users
  end
end
