class CreateSaleClose < ActiveRecord::Migration[6.1]
  def change
    create_table :sale_closes do |t|
      t.string :title
      t.decimal :credit
      t.decimal :debit
      t.decimal :balance
      t.text :comment
      t.references :account

      t.timestamps
    end
  end
end
