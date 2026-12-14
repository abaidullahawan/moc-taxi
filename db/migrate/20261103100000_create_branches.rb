# Branches: stock held per branch, every stock document naming its branch,
# and users limited to some branches (Branch, BranchStock, BranchUser).
#
# products.stock / items.stock stay the company's total. The first branch
# (Branch.main) is the remainder -- the total less every other branch's
# branch_stocks row -- so it has no rows of its own, and branch_id NULL means
# it everywhere: nothing existing needs backfilling.
#
# Tenant schemas differ, so every step is guarded on its own (MySQL does not
# roll DDL back; a half-run must finish on a retry).
class CreateBranches < ActiveRecord::Migration[7.1]
  BRANCHED = %i[sales purchases sale_returns purchase_returns settlements sale_orders purchase_orders
                sale_items purchase_items sale_return_items purchase_return_items settlement_items
                product_stock_logs serial_numbers serial_adjustments daily_productions
                product_stock_exchanges].freeze
  TRANSFER_KEYED = %i[product_warranties serial_numbers warranties_in warranties_out].freeze

  def up
    unless table_exists?(:branches)
      create_table :branches do |t|
        t.string :title, null: false
        t.string :code
        t.string :address
        t.string :phone
        t.text :comment
        t.boolean :active, default: true, null: false
        t.integer :position
        t.bigint :created_by_id
        t.timestamps
        t.datetime :deleted_at
      end
    end
    add_index :branches, :deleted_at unless index_exists?(:branches, :deleted_at)

    unless table_exists?(:branch_users)
      create_table :branch_users do |t|
        t.bigint :branch_id, null: false
        t.bigint :user_id, null: false
        t.timestamps
      end
    end
    unless index_exists?(:branch_users, %i[branch_id user_id])
      add_index :branch_users, %i[branch_id user_id], unique: true
    end
    add_index :branch_users, :user_id unless index_exists?(:branch_users, :user_id)

    unless table_exists?(:branch_stocks)
      create_table :branch_stocks do |t|
        t.bigint :branch_id, null: false
        t.string :stockable_type, null: false
        t.bigint :stockable_id, null: false
        t.float :quantity, default: 0.0, null: false
        t.timestamps
      end
    end
    unless index_exists?(:branch_stocks, %i[branch_id stockable_type stockable_id])
      add_index :branch_stocks, %i[branch_id stockable_type stockable_id], unique: true,
                                                                           name: 'index_branch_stocks_on_branch_and_stockable'
    end
    unless index_exists?(:branch_stocks, %i[stockable_type stockable_id])
      add_index :branch_stocks, %i[stockable_type stockable_id]
    end

    unless table_exists?(:stock_transfers)
      create_table :stock_transfers do |t|
        t.integer :voucher_id
        t.bigint :from_branch_id
        t.bigint :to_branch_id
        t.text :comment
        t.bigint :created_by_id
        t.timestamps
        t.datetime :deleted_at
      end
    end
    %i[from_branch_id to_branch_id deleted_at].each do |column|
      add_index :stock_transfers, column unless index_exists?(:stock_transfers, column)
    end

    unless table_exists?(:stock_transfer_items)
      create_table :stock_transfer_items do |t|
        t.bigint :stock_transfer_id, null: false
        t.bigint :product_id
        t.bigint :item_id
        t.float :quantity, default: 0.0, null: false
        t.text :serial
        t.text :comment
        t.timestamps
        t.datetime :deleted_at
      end
    end
    %i[stock_transfer_id product_id item_id deleted_at].each do |column|
      add_index :stock_transfer_items, column unless index_exists?(:stock_transfer_items, column)
    end

    BRANCHED.each do |table|
      next unless table_exists?(table)

      add_column table, :branch_id, :bigint unless column_exists?(table, :branch_id)
      add_index table, :branch_id unless index_exists?(table, :branch_id)
    end

    TRANSFER_KEYED.each do |table|
      next unless table_exists?(table)

      add_column table, :stock_transfer_id, :bigint unless column_exists?(table, :stock_transfer_id)
      add_index table, :stock_transfer_id unless index_exists?(table, :stock_transfer_id)
    end
  end

  def down
    TRANSFER_KEYED.each do |table|
      next unless table_exists?(table)

      remove_index table, :stock_transfer_id if index_exists?(table, :stock_transfer_id)
      remove_column table, :stock_transfer_id if column_exists?(table, :stock_transfer_id)
    end
    BRANCHED.each do |table|
      next unless table_exists?(table)

      remove_index table, :branch_id if index_exists?(table, :branch_id)
      remove_column table, :branch_id if column_exists?(table, :branch_id)
    end
    %i[stock_transfer_items stock_transfers branch_stocks branch_users branches].each do |table|
      drop_table table if table_exists?(table)
    end
  end
end
