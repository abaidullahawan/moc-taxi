class AddTransferFeeInRemarks < ActiveRecord::Migration[6.1]
  def change
    add_column :remarks, :transfer_fee, :float
  end
end
