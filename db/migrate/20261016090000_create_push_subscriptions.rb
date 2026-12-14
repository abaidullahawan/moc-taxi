# Browser push subscriptions (see PushSubscription). Lives in the central
# database next to users: a subscription belongs to a user, not a company, and
# the sending job never opens a tenant. Guarded so running it against a tenant
# by mistake, or twice, is harmless.
class CreatePushSubscriptions < ActiveRecord::Migration[7.1]
  def up
    return if table_exists?(:push_subscriptions)

    create_table :push_subscriptions do |t|
      t.integer :user_id, null: false
      t.text :endpoint, null: false
      t.string :endpoint_digest, limit: 64, null: false
      t.string :p256dh, null: false
      t.string :auth, null: false
      t.string :user_agent, limit: 512
      t.datetime :last_sent_at
      t.timestamps
    end
    add_index :push_subscriptions, :endpoint_digest, unique: true
    add_index :push_subscriptions, :user_id
  end

  def down
    drop_table :push_subscriptions, if_exists: true
  end
end
