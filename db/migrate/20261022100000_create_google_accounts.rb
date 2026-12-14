# Google logins for Lead Automations' "Add row to Google Sheet" step
# (GoogleAccount, LeadFlowSheet). Central database, next to
# facebook_accounts; guarded, so a run against a tenant or a second run is
# harmless.
class CreateGoogleAccounts < ActiveRecord::Migration[7.1]
  def up
    return if table_exists?(:google_accounts)

    create_table :google_accounts, charset: 'utf8mb4', collation: 'utf8mb4_unicode_ci' do |t|
      t.string :company, null: false
      t.string :google_user_id, null: false
      t.string :email
      t.string :name
      t.string :picture_url, limit: 1024
      t.text :refresh_token_ciphertext
      t.text :access_token_ciphertext
      t.datetime :access_token_expires_at
      t.integer :connected_by_id
      t.timestamps
    end
    add_index :google_accounts, %i[company google_user_id], unique: true
  end

  def down
    drop_table :google_accounts, if_exists: true
  end
end
