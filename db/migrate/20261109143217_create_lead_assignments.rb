# One row per time a lead is handed to someone (LeadAssignment): who got it,
# by whom or by what, the deadline to respond by when lead routing is on
# (LeadRoutingSettings), whether and how they responded, and how the hand-off
# ended. The Lead Response report reads it; LeadRoutingJob moves a lead on
# when its open row passes the deadline.
#
# Per-tenant table. Guarded on table_exists? so a re-run on a tenant restored
# from a dump that already has it is a no-op.
class CreateLeadAssignments < ActiveRecord::Migration[6.1]
  def up
    return if table_exists?(:lead_assignments)

    create_table :lead_assignments do |t|
      t.bigint   :lead_id, null: false
      t.integer  :user_id, null: false
      t.integer  :assigned_by_id
      t.string   :source, null: false, default: 'manual'
      t.integer  :attempt, null: false, default: 1
      t.datetime :assigned_at, null: false
      t.datetime :due_at
      t.datetime :responded_at
      t.string   :response_kind
      t.string   :outcome, null: false, default: 'open'
      t.datetime :closed_at
      t.timestamps
    end

    add_index :lead_assignments, [:lead_id, :id], name: 'index_lead_assignments_on_lead_and_id'
    add_index :lead_assignments, [:outcome, :due_at], name: 'index_lead_assignments_on_outcome_and_due_at'
    add_index :lead_assignments, [:user_id, :assigned_at], name: 'index_lead_assignments_on_user_and_assigned_at'
    add_index :lead_assignments, :assigned_at
  end

  def down
    drop_table :lead_assignments, if_exists: true
  end
end
