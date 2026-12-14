class AddDeletedAtToPayment < ActiveRecord::Migration[6.1]
  def change
    # Soft delete support
    unless column_exists?(:payments, :deleted_at)
      add_column :payments, :deleted_at, :datetime
      add_index  :payments, :deleted_at
    end

    # Transaction timestamp
    add_column :payments, :transaction_at, :datetime unless column_exists?(:payments, :transaction_at)

    # Payment balance
    add_column :payments, :payment_balance, :string unless column_exists?(:payments, :payment_balance)
  end
end
