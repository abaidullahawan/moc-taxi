class CreateReports < ActiveRecord::Migration[6.1]
  def change
    drop_table :reports, if_exists: true
    create_table :reports do |t|
      t.string :title
      t.string :description
      t.string :link
      t.string :report_model 
      t.json :extra_json
      t.timestamps
    end
  end
end
