class AddDeletedAtToTables < ActiveRecord::Migration[6.1]
  def change
    add_column :csv_templates, :deleted_at, :datetime
    add_index :csv_templates, :deleted_at

    add_column :pdf_templates, :deleted_at, :datetime
    add_index :pdf_templates, :deleted_at

    add_column :reports, :deleted_at, :datetime
    add_index :reports, :deleted_at
  end
end
