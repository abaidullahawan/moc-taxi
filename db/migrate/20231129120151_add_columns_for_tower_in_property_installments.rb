class AddColumnsForTowerInPropertyInstallments < ActiveRecord::Migration[6.1]
  def change
    add_column :property_installments, :installment_type, :string
  end
end
