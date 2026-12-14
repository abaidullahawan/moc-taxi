class CreateLeadStatus < ActiveRecord::Migration[6.1]
  def change
    create_table :lead_statuses do |t|
      t.string :title
      t.string :code
      t.text :comment
      t.datetime :deleted_at

      t.timestamps
    end
    
    add_index :lead_statuses, :deleted_at
  end
end
