class AddDeletedAtToPdfTemplateElements < ActiveRecord::Migration[6.1]
  def change
    add_column :pdf_template_elements, :deleted_at, :datetime
    add_index :pdf_template_elements, :deleted_at
  end
end
