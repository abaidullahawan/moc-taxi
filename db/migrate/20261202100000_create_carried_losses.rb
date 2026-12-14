# frozen_string_literal: true

# A month's loss carried into the next month on the Product Report (its
# "Add loss to <month> expense" button): CarriedLoss. A report line only --
# no Expense, ExpenseEntry or Payment, so no cash or bank account moves.
#
# One row per loss month. Guarded, as tenant schemas differ: a no-op where
# the table already exists.
class CreateCarriedLosses < ActiveRecord::Migration[7.1]
  def up
    return if table_exists?(:carried_losses)

    create_table :carried_losses do |t|
      t.date :loss_month, null: false
      t.date :added_on, null: false
      t.decimal :amount, precision: 15, scale: 2, null: false
      t.integer :user_id
      t.timestamps
    end
    add_index :carried_losses, :loss_month, unique: true
    add_index :carried_losses, :added_on
  end

  def down
    drop_table :carried_losses, if_exists: true
  end
end
