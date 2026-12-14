class AddInwardOutwardRefsToDependents < ActiveRecord::Migration[6.1]
  LEDGER_REFS = %i[
    order_inward_id order_outward_id
    cold_storage_inward_id cold_storage_outward_id
  ].freeze

  SALARY_REFS = %i[cold_storage_inward_id cold_storage_outward_id].freeze

  def change
    LEDGER_REFS.each do |ref|
      add_column :ledger_books, ref, :bigint unless column_exists?(:ledger_books, ref)
      add_index :ledger_books, ref unless index_exists?(:ledger_books, ref)
    end

    # Carriage/loading wage postings on racked vouchers.
    SALARY_REFS.each do |ref|
      add_column :salary_details, ref, :bigint unless column_exists?(:salary_details, ref)
      add_index :salary_details, ref unless index_exists?(:salary_details, ref)
    end
  end
end
