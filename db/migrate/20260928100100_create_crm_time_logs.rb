# Active time spent on CRM pages, one row per user per day.
#
# Filled by the heartbeat in layouts/shared/_crm_time_heartbeat (see
# CrmTimeLogsController): each accepted ping adds its seconds to the day's row
# with an upsert, which is why (user_id, date) is unique.
class CreateCrmTimeLogs < ActiveRecord::Migration[6.1]
  def up
    return if table_exists?(:crm_time_logs)

    create_table :crm_time_logs do |t|
      t.integer :user_id, null: false
      t.date    :date, null: false
      t.integer :seconds, null: false, default: 0
      t.timestamps
    end

    add_index :crm_time_logs, [:user_id, :date], unique: true
    add_index :crm_time_logs, :date
  end

  def down
    drop_table :crm_time_logs, if_exists: true
  end
end
