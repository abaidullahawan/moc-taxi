class CreateCsvTemplates < ActiveRecord::Migration[6.1]
  def change
    create_table :csv_templates do |t|
      t.string :title
      t.string :table_name
      t.json :header
      t.text :comment
      t.string :method_name
      t.text :instruction
      t.timestamps
    end
  end
end