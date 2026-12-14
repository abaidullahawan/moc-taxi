class AddLeadIdToCallLogs < ActiveRecord::Migration[6.1]
  def change
    add_column :call_logs, :lead_id, :integer
    add_index  :call_logs, :lead_id
  end
end
