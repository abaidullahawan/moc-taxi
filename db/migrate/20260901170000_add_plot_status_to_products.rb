# Product declares `enum plot_status: ...`, and Rails 7.1 raises
# "Undeclared attribute type for enum 'plot_status'" at model load when the
# backing column is absent — which takes down every page that touches Product,
# not just the housing-scheme dropdown that reads it.
#
# The column is already in schema.rb (products.plot_status, integer) but no
# migration ever created it, so databases built from an older dump never got
# it. Tenants switch database per request (ApplicationRecord.set_connection),
# so a tenant restored from such a dump — coldstorage/pos_restore — crashed on
# the dashboard while pos_dev was fine.
#
# Guarded so it is safe to run against every tenant database, including the
# ones that already have the column.
class AddPlotStatusToProducts < ActiveRecord::Migration[7.1]
  def up
    add_column :products, :plot_status, :integer unless column_exists?(:products, :plot_status)
  end

  def down
    remove_column :products, :plot_status if column_exists?(:products, :plot_status)
  end
end
