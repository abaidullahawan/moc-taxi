# Lead Automations (LeadFlow): Facebook Lead Ads straight into the CRM.
#
# All three tables live in the central database next to users and
# api_tokens, because Meta's webhook names a Page, not a company: the page has
# to be looked up before any tenant is known. Each row carries the tenant's
# connection key (`company`) instead. Guarded, so running it against a tenant
# by mistake, or twice, is harmless.
class CreateLeadFlows < ActiveRecord::Migration[7.1]
  def up
    unless table_exists?(:facebook_accounts)
      create_table :facebook_accounts, charset: 'utf8mb4', collation: 'utf8mb4_unicode_ci' do |t|
        t.string :company, null: false
        t.string :fb_user_id, null: false
        t.string :name
        t.string :picture_url, limit: 1024
        t.text :access_token_ciphertext
        t.datetime :token_expires_at
        t.integer :connected_by_id
        t.timestamps
      end
      add_index :facebook_accounts, %i[company fb_user_id], unique: true
    end

    unless table_exists?(:lead_flows)
      create_table :lead_flows, charset: 'utf8mb4', collation: 'utf8mb4_unicode_ci' do |t|
        t.string :company, null: false
        t.string :name, null: false
        t.string :status, limit: 16, null: false, default: 'draft'
        t.bigint :facebook_account_id
        t.string :page_id
        t.string :page_name
        t.string :page_picture_url, limit: 1024
        t.text :page_access_token_ciphertext
        t.string :form_id
        t.string :form_name
        t.json :questions
        t.json :field_mapping
        t.json :settings
        t.integer :created_by_id
        t.integer :runs_count, null: false, default: 0
        t.integer :leads_created_count, null: false, default: 0
        t.datetime :last_run_at
        t.datetime :activated_at
        t.timestamps
      end
      add_index :lead_flows, %i[page_id status]
      add_index :lead_flows, :company
    end

    return if table_exists?(:lead_flow_runs)

    create_table :lead_flow_runs, charset: 'utf8mb4', collation: 'utf8mb4_unicode_ci' do |t|
      t.bigint :lead_flow_id, null: false
      t.string :company, null: false
      t.string :leadgen_id, null: false
      t.string :form_id
      t.string :ad_id
      t.string :source, limit: 16, null: false, default: 'webhook'
      t.string :status, limit: 16, null: false, default: 'queued'
      t.integer :lead_id
      t.string :lead_name
      t.json :answers
      t.json :meta
      t.text :error
      t.integer :attempts, null: false, default: 0
      t.datetime :lead_created_at
      t.datetime :finished_at
      t.timestamps
    end
    add_index :lead_flow_runs, %i[lead_flow_id leadgen_id], unique: true
    add_index :lead_flow_runs, %i[lead_flow_id created_at]
    add_index :lead_flow_runs, %i[company status]
  end

  def down
    drop_table :lead_flow_runs, if_exists: true
    drop_table :lead_flows, if_exists: true
    drop_table :facebook_accounts, if_exists: true
  end
end
