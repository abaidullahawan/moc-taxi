class AddPhoneAndCnicToRemarks < ActiveRecord::Migration[6.1]
  def change
    add_column :remarks, :from_cnic, :string
    add_column :remarks, :from_phone, :string
  end
end
