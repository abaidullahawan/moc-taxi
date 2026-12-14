class AddDefaultContentToTemplates < ActiveRecord::Migration[6.1]
  def change
    add_column :csv_templates, :default_content, :json
    add_column :pdf_templates, :default_content, :json
  end
end
