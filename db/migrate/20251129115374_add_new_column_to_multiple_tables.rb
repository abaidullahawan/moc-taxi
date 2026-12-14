# This migration adds a new column to all the specified tables.
# You can modify the column name and type as needed.
class AddNewColumnToMultipleTables < ActiveRecord::Migration[6.1]

  def change
    tables = [
      "accounts",
      "attendances",
      "chart_of_account_links",
      "cities",
      "countries",
      "compaign_entries",
      "compaigns",
      "contacts",
      "crontests",
      "csv_templates",
      "daily_attendances",
      "daily_sales",
      "db_backup_files",
      "deals",
      "expense_entries",
      "expense_entry_vouchers",
      "expense_vouchers",
      "expenses",
      "follow_ups",
      "gates",
      "helps",
      "import_mappings",
      "investments",
      "items",
      "ledger_books",
      "links",
      "loans",
      "maintenances",
      "map_columns",
      "map_images",
      "markers",
      "materials",
      "notes",
      "order_items",
      "orders",
      "parking_sites",
      "payments",
      "pdf_template_elements",
      "pdf_templates",
      "plot_divisions",
      "plot_map_images",
      "pos_settings",
      "product_stock_exchanges",
      "product_stocks",
      "product_warranties",
      "production_block_types",
      "production_blocks",
      "production_cycles",
      "productions",
      "profit_reports",
      "project_expenses",
      "project_investments",
      "projects",
      "property_installments",
      "property_plans",
      "sms_logs",
      "staff_deals",
      "staff_ledger_books",
      "staff_raw_products",
      "sticky_notes",
      "sys_user_projects",
      "user_groups",
      "user_permissions",
      "warranties"
    ]

    # Iterate over each table and add the new column.
    tables.each do |table_name|
      add_column table_name.to_sym, :code, :string unless column_exists?(table_name.to_sym, :code)
    end
  end
end
