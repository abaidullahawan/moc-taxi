# Indexes for the dashboard's date-range aggregates.
#
# Every dashboard figure is "sum/count this table between two timestamps", and
# none of these tables had an index on created_at. On the restored production
# database each of those was a scan: SUM(credit) over ledger_books examined
# 15,480 rows and took ~96ms, and the dashboard runs six such queries, so a
# single page load spent well over a second inside MySQL.
#
# The paranoid tables get a COMPOSITE (deleted_at, created_at) rather than an
# index on created_at alone. acts_as_paranoid appends `deleted_at IS NULL` to
# every query, so MySQL was already choosing the deleted_at index and then
# filtering the date in the row body; leading with deleted_at lets one index
# satisfy both halves. Measured on ledger_books: 96ms -> 0.8ms, rows examined
# 15,480 -> 1.
#
# Tables without a deleted_at column get the plain created_at index.
#
# Written with if_not_exists so it is safe across the tenant databases, which
# have drifted: some already carry a subset of these.
class AddDashboardCreatedAtIndexes < ActiveRecord::Migration[7.1]
  # [table, columns]
  PARANOID = %i[ledger_books payments expense_entries staff_ledger_books].freeze
  PLAIN    = %i[purchase_sale_details purchase_sale_items orders salaries].freeze

  def change
    PARANOID.each do |table|
      next unless table_exists?(table)
      next unless column_exists?(table, :deleted_at) && column_exists?(table, :created_at)

      add_index table, %i[deleted_at created_at],
                name: "idx_#{table}_deleted_created",
                if_not_exists: true
    end

    PLAIN.each do |table|
      next unless table_exists?(table)
      next unless column_exists?(table, :created_at)

      # A few of these do carry deleted_at despite not being paranoid models;
      # prefer the composite there for the same reason as above.
      if column_exists?(table, :deleted_at)
        add_index table, %i[deleted_at created_at],
                  name: "idx_#{table}_deleted_created",
                  if_not_exists: true
      else
        add_index table, :created_at,
                  name: "idx_#{table}_created_at",
                  if_not_exists: true
      end
    end

    # V2::Analytics::FinancialOverviewPayload keys its cache on
    # MAX(updated_at) per table, which without this was itself a scan —
    # 83ms on ledger_books, i.e. the cache lookup cost more than some of the
    # work it was avoiding. 83ms -> 0.9ms with the index.
    %i[purchase_sale_details expense_entries ledger_books].each do |table|
      next unless table_exists?(table)
      next unless column_exists?(table, :updated_at)

      if column_exists?(table, :deleted_at)
        add_index table, %i[deleted_at updated_at],
                  name: "idx_#{table}_deleted_updated",
                  if_not_exists: true
      else
        add_index table, :updated_at,
                  name: "idx_#{table}_updated_at",
                  if_not_exists: true
      end
    end
  end
end
