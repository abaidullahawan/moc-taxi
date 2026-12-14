class AddCodeToReports < ActiveRecord::Migration[6.1]
  def change
    add_column :reports, :code, :string, if_not_exists:true
  end
end
