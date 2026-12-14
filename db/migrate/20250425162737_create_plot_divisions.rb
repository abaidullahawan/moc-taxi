class CreatePlotDivisions < ActiveRecord::Migration[6.1]
  def change
    create_table :plot_divisions do |t|
      t.integer :owner_id
      t.integer :first_owner_id
      t.integer :first_owner_marla
      t.integer :first_owner_sqft
      t.integer :second_owner_id
      t.integer :second_owner_marla
      t.integer :second_owner_sqft
      t.text :comment
      t.string :division_type
      t.references :plot_division_able, polymorphic: true, null: false
      t.float :division_fee

      t.timestamps
    end
  end
end
