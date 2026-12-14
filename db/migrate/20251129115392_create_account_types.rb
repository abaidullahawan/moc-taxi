class CreateAccountTypes < ActiveRecord::Migration[6.1]
  def change
    # Create table if it doesn't already exist
    unless table_exists?(:account_types)
      create_table :account_types do |t|
        t.string :code
        t.string :title
        t.text :comment
        t.json :extra_settings
        t.datetime :deleted_at
        t.timestamps
      end
    end

    # Ensure reference exists on accounts
    # unless column_exists?(:accounts, :account_type_id)
    #   add_reference :accounts, :account_type, foreign_key: true
    
    #   # Backfill example (assign default type_id = 1)
    #   reversible do |dir|
    #     dir.up { Account.update_all(account_type_id: 1) }
    #   end
    # end

    # reversible do |dir|
    #   dir.up do
    #     say_with_time "Seeding default account types" do
    #       # Define a lightweight model only for migration
    #       account_type_class = Class.new(ActiveRecord::Base) do
    #         self.table_name = "account_types"
    #       end

    #       account_type_class.create!(title: "Cash", code: "cash")
    #       account_type_class.create!(title: "Bank", code: "bank")
    #     end
    #   end
    # end
  end
end
