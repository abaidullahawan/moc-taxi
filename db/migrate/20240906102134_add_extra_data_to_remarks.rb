class AddExtraDataToRemarks < ActiveRecord::Migration[6.1]
  def change
    add_column :remarks, :extra_data, :json, if_not_exists: true
  end
end
