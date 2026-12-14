class CreateHelp < ActiveRecord::Migration[6.1]
  def change
    create_table :helps do |t|
      t.string :controller
      t.string :function
      t.string :page
      t.string :system_link
      t.json :help_links

      t.timestamps
    end
  end
end
