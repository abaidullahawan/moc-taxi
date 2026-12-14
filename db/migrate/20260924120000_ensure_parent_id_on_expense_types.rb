# Re-applies 20251129115415_add_parent_id_to_expense_type on any tenant that is
# missing the column.
#
# aazestate_production has that version recorded in schema_migrations but no
# expense_types.parent_id column -- the inconsistency came in with the dump it
# was restored from on 2026-09-14. db:migrate skips a recorded version, so the
# original migration can never repair it, and every page touching the parent
# link fails there (the Expenses tree view with Unknown column, the expense
# type form with NoMethodError).
#
# A new version runs everywhere and is a no-op wherever the column, index and
# foreign key already exist (checked on every production tenant 2026-09-24),
# so it also repairs any tenant later restored from a dump with the same gap.
class EnsureParentIdOnExpenseTypes < ActiveRecord::Migration[6.1]
  INDEX_NAME = 'index_expense_types_on_parent_id_and_title'

  # Each step is guarded on its own rather than returning early once the column
  # exists: MySQL does not roll DDL back, so a run that added the column and
  # then failed on the foreign key would otherwise never finish on a retry.
  def up
    unless column_exists?(:expense_types, :parent_id)
      # The column must match the table's own id exactly or the foreign key is
      # rejected. It is `int` on the production tenants but `bigint unsigned`
      # on some older databases, so it is read rather than assumed.
      id_type = columns(:expense_types).find { |c| c.name == 'id' }.sql_type
      add_column :expense_types, :parent_id, id_type, null: true
    end

    # Same unique index and foreign key as the original migration. The index
    # leads with parent_id, so it also serves as the foreign key's index.
    #
    # Some databases carry an index under this name on (title) alone, which
    # both blocks add_index (MySQL rejects the duplicate name) and wrongly
    # forbids the same title under different parents -- so a same-named index
    # on the wrong columns is replaced. Dropping it cannot orphan the foreign
    # key: it does not lead with parent_id, so MySQL never picked it for that.
    unless index_exists?(:expense_types, [:parent_id, :title], name: INDEX_NAME)
      remove_index :expense_types, name: INDEX_NAME if index_name_exists?(:expense_types, INDEX_NAME)
      add_index :expense_types, [:parent_id, :title], unique: true, name: INDEX_NAME
    end

    unless foreign_key_exists?(:expense_types, :expense_types, column: :parent_id)
      add_foreign_key :expense_types, :expense_types,
                      column: :parent_id, on_delete: :nullify
    end
  end

  # Nothing to undo: on most tenants the column belongs to the original
  # migration, and removing it here would break them.
  def down; end
end
