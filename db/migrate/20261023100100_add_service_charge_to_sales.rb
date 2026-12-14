# A restaurant bill's service charge (Restaurant::BillOrder). It is part of
# total_bill, so the ledger and the Sale account take it as they take the
# lines; this column is what lets the invoice print it on its own row.
# Tenant database column; guarded so a second run is harmless.
class AddServiceChargeToSales < ActiveRecord::Migration[7.1]
  def up
    return unless table_exists?(:sales)
    return if column_exists?(:sales, :service_charge)

    add_column :sales, :service_charge, :float, default: 0.0
  end

  def down
    remove_column :sales, :service_charge if column_exists?(:sales, :service_charge)
  end
end
