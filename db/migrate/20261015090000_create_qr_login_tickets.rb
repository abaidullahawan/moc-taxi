# One-time tickets for "Sign in with QR" (see QrLoginTicket). Lives in the
# central database next to users: the device claiming a ticket is signed out,
# so no tenant has been picked yet. Guarded so running it against a tenant by
# mistake, or twice, is harmless.
class CreateQrLoginTickets < ActiveRecord::Migration[7.1]
  def up
    return if table_exists?(:qr_login_tickets)

    create_table :qr_login_tickets do |t|
      t.string :kind, limit: 8, null: false
      t.string :status, limit: 12, null: false, default: 'pending'
      t.string :token_digest, limit: 64, null: false
      t.string :secret_digest, limit: 64
      t.string :short_code, limit: 8
      t.integer :user_id
      t.datetime :expires_at, null: false

      t.string :requester_ip, limit: 64
      t.string :requester_user_agent, limit: 512
      t.string :requester_location
      t.string :approver_ip, limit: 64
      t.string :approver_user_agent, limit: 512
      t.string :claimer_ip, limit: 64
      t.string :claimer_user_agent, limit: 512

      t.datetime :approved_at
      t.datetime :denied_at
      t.datetime :used_at
      t.timestamps
    end
    add_index :qr_login_tickets, :token_digest, unique: true
    add_index :qr_login_tickets, :short_code, unique: true
    add_index :qr_login_tickets, :user_id
    add_index :qr_login_tickets, %i[status expires_at]
  end

  def down
    drop_table :qr_login_tickets, if_exists: true
  end
end
