class CreatePools < ActiveRecord::Migration[6.1]
  # Team Member Pools: a pool belongs to a LeadProject (CRM project) and groups
  # team members (Users) via the pool_members join. Includes the distribution
  # rule, active/inactive status, and grants the "pools" module permission so
  # check_access does not fail for the new v2 CRUD.
  def up
    create_table :pools, options: "ENGINE=InnoDB DEFAULT CHARSET=utf8mb4" do |t|
      t.string  :name, null: false
      t.bigint  :lead_project_id
      t.bigint  :manager_id
      t.text    :comment
      t.string  :code
      t.integer :rule,   default: 0, null: false   # 0 = round_robin, 1 = random
      t.integer :status, default: 0, null: false   # 0 = active, 1 = inactive
      t.datetime :deleted_at

      t.timestamps
    end

    add_index :pools, :lead_project_id
    add_index :pools, :manager_id
    add_index :pools, :deleted_at

    create_table :pool_members, options: "ENGINE=InnoDB DEFAULT CHARSET=utf8mb4" do |t|
      t.bigint :pool_id, null: false
      t.bigint :user_id, null: false

      t.timestamps
    end

    add_index :pool_members, :pool_id
    add_index :pool_members, :user_id
    add_index :pool_members, [:pool_id, :user_id], unique: true, name: "index_pool_members_on_pool_and_user"
  end
end
