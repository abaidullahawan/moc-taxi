class AddDeletedAtToKeeprAccountParanoiac < ActiveRecord::Migration[6.1]
  def change
    add_column :keepr_accounts, :deleted_at, :datetime
    add_index :keepr_accounts, :deleted_at
    add_column :keepr_journals, :deleted_at, :datetime
    add_index :keepr_journals, :deleted_at
  end
end
