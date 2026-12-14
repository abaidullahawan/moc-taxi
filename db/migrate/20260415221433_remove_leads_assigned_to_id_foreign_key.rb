class RemoveLeadsAssignedToIdForeignKey < ActiveRecord::Migration[6.1]
  def change
    remove_foreign_key :leads, column: :assigned_to_id
  end
end
