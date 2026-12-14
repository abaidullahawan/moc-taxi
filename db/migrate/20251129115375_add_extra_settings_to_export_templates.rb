class AddExtraSettingsToExportTemplates < ActiveRecord::Migration[6.1]
  def change
    add_column :pdf_templates, :extra_settings, :json
    add_column :csv_templates, :extra_settings, :json
  end
end

