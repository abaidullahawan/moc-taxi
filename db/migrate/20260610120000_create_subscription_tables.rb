class CreateSubscriptionTables < ActiveRecord::Migration[6.1] 
  def change
    create_table :subscriptions, options: "ENGINE=InnoDB DEFAULT CHARSET=utf8mb4" do |t|
      t.string   :company_type, null: false
      t.integer  :status,  default: 0, null: false   # 0 = active, 1 = inactive
      t.string   :plan
      t.decimal  :amount, precision: 12, scale: 2
      t.date     :started_on
      t.date     :expires_on
      t.text     :notes

      t.timestamps
    end
    add_index :subscriptions, :company_type, unique: true

    create_table :subscription_payments, options: "ENGINE=InnoDB DEFAULT CHARSET=utf8mb4" do |t|
      t.bigint   :subscription_id, null: false
      t.date     :period,          null: false                       # first day of the billing month
      t.decimal  :amount, precision: 12, scale: 2, default: 0, null: false  # charge due
      t.integer  :status,          default: 0, null: false           # legacy 0=due/1=paid (unused — status is derived)
      t.date     :paid_on                                            # legacy (unused)
      t.string   :payment_method                                     # legacy (unused)
      t.string   :reference                                          # legacy (unused)
      t.text     :notes

      t.timestamps

      t.decimal  :amount_paid, precision: 12, scale: 2, default: 0, null: false  # cumulative received
      t.json     :payments_log                                       # [{amount, on, method, reference}, ...]
    end

    add_index :subscription_payments, :subscription_id
    add_index :subscription_payments, [:subscription_id, :period], unique: true, name: "idx_sub_payments_on_sub_and_period"
  end
end
