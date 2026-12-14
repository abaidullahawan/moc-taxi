class AddAccountRefer < ActiveRecord::Migration[6.1]
  def change
    # Create table if it doesn't already exist
    # Ensure reference exists on accounts
    # remove_column :accounts, :account_type_id if column_exists?(:accounts, :account_type_id)
    add_reference :accounts, :account_type_id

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
