class AddChartOfAccountLinks < ActiveRecord::Migration[6.1]
  def change
    create_table :chart_of_account_links do |t|
      t.references :chartable, polymorphic: true, index: true
      t.references :chart_of_account
      t.timestamps
    end
  end
end
