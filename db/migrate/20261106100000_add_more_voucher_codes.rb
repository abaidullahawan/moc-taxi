# Voucher codes for the money and stock documents (PosSetting::
# VOUCHER_CODE_DOCUMENTS, VoucherCode):
#
#   stock_transfers.code   new; a transfer had only its id
#   <form table>.code      the code their forms have always shown. Every tenant
#                          should have it, but tenant schemas differ and the
#                          codes are now written there, so it is added wherever
#                          it is missing.
#
# No unique index, as for AddVoucherCodes: a prefix typed codes already used
# could meet one of them, and that must not refuse a payment.
#
# Tenant database tables: every step is guarded on its own.
class AddMoreVoucherCodes < ActiveRecord::Migration[7.1]
  FORM_CODE_TABLES = %i[payments ledger_books staff_ledger_books expense_vouchers expenses].freeze

  def up
    if table_exists?(:stock_transfers)
      add_column :stock_transfers, :code, :string unless column_exists?(:stock_transfers, :code)
      add_index :stock_transfers, :code unless index_exists?(:stock_transfers, :code)
    end

    FORM_CODE_TABLES.each do |table|
      next unless table_exists?(table)

      add_column table, :code, :string unless column_exists?(table, :code)
    end
  end

  # The form tables keep their column: it was there before, on every tenant
  # that saw these forms.
  def down
    return unless table_exists?(:stock_transfers)

    remove_index :stock_transfers, :code if index_exists?(:stock_transfers, :code)
    remove_column :stock_transfers, :code if column_exists?(:stock_transfers, :code)
  end
end
