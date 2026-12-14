# The v2 modules expect `acts_as_paranoid` on the model they list (the generic
# index renders an Archived tab off `only_deleted` and offers restore), so the
# four new header tables get a deleted_at.
class AddDeletedAtToInwardOutwardTables < ActiveRecord::Migration[6.1]
  TABLES = %i[order_inwards order_outwards cold_storage_inwards cold_storage_outwards].freeze

  def change
    TABLES.each do |table|
      add_column table, :deleted_at, :datetime
      add_index table, :deleted_at
    end
  end
end
