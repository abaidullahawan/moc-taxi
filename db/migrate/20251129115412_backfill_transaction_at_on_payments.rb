class BackfillTransactionAtOnPayments < ActiveRecord::Migration[6.1]
  def up
    say_with_time "Backfilling transaction_at for existing payments" do
      execute <<~SQL
        UPDATE payments
        SET transaction_at = created_at
        WHERE transaction_at IS NULL;
      SQL
    end
  end

  def down
  end
end
