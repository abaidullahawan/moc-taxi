class AddCanPermitToUser < ActiveRecord::Migration[6.1]
  def change
    add_column :users, :can_permit, :boolean, default:false
  end
end
