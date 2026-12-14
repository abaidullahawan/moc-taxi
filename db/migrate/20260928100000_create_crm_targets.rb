# Monthly KPI targets for the CRM Summary's Team Performance tab.
#
# One row per (kpi, month, user). user_id NULL is the tenant-wide team target;
# when there is none, the team target is the sum of its members' targets.
# `month` is always the first day of the month.
#
# Guarded on table_exists? so a re-run on a tenant restored from a dump that
# already has the table is a no-op (see 20260924120000 for why that matters).
class CreateCrmTargets < ActiveRecord::Migration[6.1]
  def up
    return if table_exists?(:crm_targets)

    create_table :crm_targets do |t|
      t.string  :kpi, null: false
      t.date    :month, null: false
      t.integer :user_id
      t.decimal :value, precision: 12, scale: 2, null: false, default: 0
      t.timestamps
    end

    add_index :crm_targets, [:month, :kpi, :user_id], name: 'index_crm_targets_on_month_kpi_user'
    add_index :crm_targets, :user_id
  end

  def down
    drop_table :crm_targets, if_exists: true
  end
end
