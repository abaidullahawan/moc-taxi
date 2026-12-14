class CreateLead < ActiveRecord::Migration[6.1]
  def change
    create_table :leads do |t|
      t.bigint :deal_type_id
      t.bigint :lead_project_id
      t.integer :assigned_to_id
      t.bigint :lead_status_id
      t.bigint :client_status_id
      t.bigint :lead_source_id
      t.string :code
      t.string :cnic
      t.string :name
      t.integer :status
      t.string :occupation
      t.text :ntn
      t.string :father
      t.string :nom_name
      t.string :nom_father
      t.string :nom_cnic
      t.string :nom_relation
      t.json :cms_data
      t.datetime :deleted_at

      t.timestamps
    end

    add_foreign_key :leads, :deal_types, column: :deal_type_id
    add_foreign_key :leads, :lead_projects, column: :lead_project_id
    add_foreign_key :leads, :users, column: :assigned_to_id
    add_foreign_key :leads, :lead_statuses, column: :lead_status_id
    add_foreign_key :leads, :client_statuses, column: :client_status_id
    add_foreign_key :leads, :lead_sources, column: :lead_source_id

    add_index :leads, :deal_type_id
    add_index :leads, :lead_project_id
    add_index :leads, :assigned_to_id
    add_index :leads, :lead_status_id
    add_index :leads, :client_status_id
    add_index :leads, :lead_source_id
    add_index :leads, :deleted_at
  end
end
