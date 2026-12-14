class AddAssignedAtToLeads < ActiveRecord::Migration[6.1]
  def up
    add_column :leads, :assigned_at, :datetime unless column_exists?(:leads, :assigned_at)
    add_index :leads, :assigned_at unless index_exists?(:leads, :assigned_at)

    execute <<~SQL.squish
      UPDATE leads
      SET assigned_at = created_at
      WHERE assigned_to_id IS NOT NULL AND assigned_at IS NULL
    SQL
  end

  def down
    remove_index :leads, :assigned_at if index_exists?(:leads, :assigned_at)
    remove_column :leads, :assigned_at if column_exists?(:leads, :assigned_at)
  end
end
