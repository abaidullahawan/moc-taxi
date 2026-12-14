class AddInvoicingToSubscriptionPayments < ActiveRecord::Migration[6.1]
  def up
    add_column :subscription_payments, :invoice_number, :string unless column_exists?(:subscription_payments, :invoice_number)
    add_column :subscription_payments, :issued_on,      :date   unless column_exists?(:subscription_payments, :issued_on)
    add_column :subscription_payments, :due_on,         :date   unless column_exists?(:subscription_payments, :due_on)

    unless index_exists?(:subscription_payments, :invoice_number, name: 'idx_sub_payments_on_invoice_number')
      add_index :subscription_payments, :invoice_number, unique: true, name: 'idx_sub_payments_on_invoice_number'
    end

    # Backfill: every pre-existing bill becomes an invoice, numbered in the order
    # it was billed so old rows get stable, non-colliding numbers.
    seq = Hash.new(0)
    select_rows('SELECT id, period FROM subscription_payments WHERE invoice_number IS NULL ORDER BY period ASC, id ASC').each do |id, period|
      date = period.is_a?(String) ? Date.parse(period) : period.to_date
      seq[date.year] += 1
      number = format('INV-%d-%04d', date.year, seq[date.year])
      execute <<~SQL
        UPDATE subscription_payments
           SET invoice_number = #{quote(number)},
               issued_on      = #{quote(date)},
               due_on         = #{quote(date.end_of_month)}
         WHERE id = #{id.to_i}
      SQL
    end
  end

  def down
    remove_index  :subscription_payments, name: 'idx_sub_payments_on_invoice_number' if index_exists?(:subscription_payments, :invoice_number, name: 'idx_sub_payments_on_invoice_number')
    remove_column :subscription_payments, :invoice_number if column_exists?(:subscription_payments, :invoice_number)
    remove_column :subscription_payments, :issued_on      if column_exists?(:subscription_payments, :issued_on)
    remove_column :subscription_payments, :due_on         if column_exists?(:subscription_payments, :due_on)
  end
end
