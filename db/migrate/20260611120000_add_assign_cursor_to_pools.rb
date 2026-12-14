class AddAssignCursorToPools < ActiveRecord::Migration[6.1]
  # Persistent round-robin position for the pool. Each time a lead is auto-assigned
  # using the round_robin rule, the cursor advances so assignments rotate fairly
  # across separate, individually-arriving leads (not just within a single batch).
  def change
    add_column :pools, :assign_cursor, :integer, default: 0, null: false
  end
end
