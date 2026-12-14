class CreateComplaintResponses < ActiveRecord::Migration[6.1]
  def up
    unless table_exists?(:complaint_responses)
      create_table :complaint_responses do |t|
        t.integer :complaint_id, null: false
        t.integer :user_id, null: false
        t.text :body, null: false
        t.datetime :deleted_at

        t.timestamps
      end

      add_index :complaint_responses, :complaint_id
      add_index :complaint_responses, :user_id
      add_index :complaint_responses, :deleted_at
      add_index :complaint_responses, :created_at
    end

    # Move any existing single developer_response into the history table.
    say_with_time 'backfill complaint_responses from developer_response' do
      execute <<-SQL.squish
        INSERT INTO complaint_responses (complaint_id, user_id, body, created_at, updated_at)
        SELECT c.id,
               COALESCE(c.responded_by_id, c.user_id),
               c.developer_response,
               COALESCE(c.responded_at, c.updated_at, c.created_at),
               COALESCE(c.responded_at, c.updated_at, c.created_at)
        FROM complaints c
        WHERE c.developer_response IS NOT NULL
          AND TRIM(c.developer_response) <> ''
          AND c.deleted_at IS NULL
          AND NOT EXISTS (
            SELECT 1 FROM complaint_responses cr
            WHERE cr.complaint_id = c.id AND cr.deleted_at IS NULL
          )
      SQL
    end
  end

  def down
    drop_table :complaint_responses if table_exists?(:complaint_responses)
  end
end
