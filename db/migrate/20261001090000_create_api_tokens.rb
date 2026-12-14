# Expiring credentials for the /api endpoints (see ApiToken). Lives in the
# central database next to users; tenant DBs never read it. Guarded so running
# it against a tenant by mistake, or twice, is harmless.
class CreateApiTokens < ActiveRecord::Migration[7.1]
  def up
    return if table_exists?(:api_tokens)

    create_table :api_tokens do |t|
      t.string :kind, limit: 16, null: false
      t.string :company, null: false
      t.integer :user_id
      t.bigint :parent_id
      t.string :name
      t.string :token_digest, limit: 64, null: false
      t.datetime :expires_at, null: false
      t.datetime :last_used_at
      t.datetime :revoked_at
      t.timestamps
    end
    add_index :api_tokens, :token_digest, unique: true
    add_index :api_tokens, :user_id
    add_index :api_tokens, :parent_id
    add_index :api_tokens, %i[kind company]
  end

  def down
    drop_table :api_tokens, if_exists: true
  end
end
