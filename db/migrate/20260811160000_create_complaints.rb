class CreateComplaints < ActiveRecord::Migration[6.1]
  def up
    create_table :complaints do |t|
      t.string :title, null: false
      t.text :description, null: false
      t.string :priority, default: 'medium', null: false
      t.string :category, default: 'other', null: false
      t.string :status, default: 'open', null: false
      t.integer :user_id, null: false
      t.text :developer_response
      t.integer :responded_by_id
      t.datetime :responded_at
      t.datetime :deleted_at

      t.timestamps
    end

    add_index :complaints, :user_id
    add_index :complaints, :deleted_at
    add_index :complaints, :status
    add_index :complaints, :priority
    add_index :complaints, :category
    add_index :complaints, :responded_by_id
  end

  def down
    drop_table :complaints if table_exists?(:complaints)
  end
end
