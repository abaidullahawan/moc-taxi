class AddReferenceOfChartOfAccountToAccounts < ActiveRecord::Migration[6.1]
  def change
    add_reference :accounts, :chart_of_account, if_not_exists: true
  end
end
