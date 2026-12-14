class CreateContracts < ActiveRecord::Migration[6.1]
  def change
    create_table :contract_types do |t|
      t.string :code, null: false
      t.string :name, null: false
      t.text :description
      t.integer :position, default: 0
      t.datetime :deleted_at

      t.timestamps
    end

    create_table :contracts do |t|
      t.references :contract_type, null: false, foreign_key: true
      t.references :contractable, polymorphic: true, null: false, type: :bigint
      t.references :party_b, polymorphic: true, null: false, type: :bigint
      t.string :title
      t.string :reference_code
      t.integer :status, default: 0, null: false
      t.date :effective_on
      t.date :expires_on
      t.text :notes
      t.integer :created_by_id
      t.datetime :deleted_at

      t.timestamps
    end

    create_table :contract_versions do |t|
      t.references :contract, null: false, foreign_key: true
      t.integer :position, default: 1, null: false
      t.text :notes
      t.integer :created_by_id
      t.datetime :deleted_at

      t.timestamps
    end

    add_index :contract_types, :code, unique: true
    add_index :contract_types, :deleted_at
    add_index :contract_versions, :deleted_at
    add_index :contracts, :deleted_at
    add_index :contracts, :status
    add_index :contracts, :expires_on
    add_index :contracts, :reference_code
  end
end
