# Inbox → Messenger / Instagram (SocialInbox): a company's Facebook Pages
# connected for messaging, their conversations and messages.
#
# Central database, like lead_flows and whatsapp_messages: Meta's webhook
# names a Page (or an Instagram account) before any tenant is known, and must
# never switch tenant databases. Each row carries the tenant's connection key
# (`company`). utf8mb4, since names and messages are full of emoji.
# Guarded, so running it against a tenant by mistake, or twice, is harmless.
class CreateSocialInbox < ActiveRecord::Migration[7.1]
  OPTIONS = { charset: 'utf8mb4', collation: 'utf8mb4_unicode_ci' }.freeze

  def up
    unless table_exists?(:social_pages)
      create_table :social_pages, **OPTIONS do |t|
        t.string :company, null: false
        t.integer :facebook_account_id
        t.string :page_id, limit: 40, null: false
        t.string :page_name
        t.string :page_picture_url, limit: 1000
        t.text :page_access_token_ciphertext
        t.string :ig_user_id, limit: 40
        t.string :ig_username
        t.string :ig_picture_url, limit: 1000
        t.boolean :enabled, null: false, default: true
        t.integer :connected_by_id
        t.datetime :synced_at
        t.string :last_error, limit: 500
        t.timestamps
      end
      add_index :social_pages, :page_id, unique: true
      add_index :social_pages, :ig_user_id
      add_index :social_pages, :company
    end

    unless table_exists?(:social_conversations)
      create_table :social_conversations, **OPTIONS do |t|
        t.string :company, null: false
        t.integer :social_page_id, null: false
        t.string :channel, limit: 12, null: false # messenger | instagram
        t.string :customer_id, limit: 40, null: false # PSID or IGSID
        t.string :name
        t.string :username
        t.string :picture_url, limit: 1000
        t.datetime :profile_checked_at
        t.datetime :last_message_at
        t.datetime :last_inbound_at
        t.string :last_text
        t.boolean :last_from_me, null: false, default: false
        t.integer :unread_count, null: false, default: 0
        t.integer :lead_id
        t.timestamps
      end
      add_index :social_conversations, %i[social_page_id channel customer_id], unique: true, name: 'idx_social_conversations_customer'
      add_index :social_conversations, %i[company channel last_message_at], name: 'idx_social_conversations_list'
    end

    return if table_exists?(:social_messages)

    create_table :social_messages, **OPTIONS do |t|
      t.string :company, null: false
      t.integer :social_conversation_id, null: false
      t.string :mid, limit: 191, null: false
      t.boolean :from_me, null: false, default: false
      t.text :body
      t.text :attachments # JSON: [{ type:, url:, name: }]
      t.string :status, limit: 12 # sent | delivered | read (our messages only)
      t.integer :sent_by_user_id
      t.datetime :sent_at, null: false
      t.timestamps
    end
    add_index :social_messages, :mid, unique: true
    add_index :social_messages, %i[social_conversation_id sent_at]
  end

  def down
    drop_table :social_messages, if_exists: true
    drop_table :social_conversations, if_exists: true
    drop_table :social_pages, if_exists: true
  end
end
