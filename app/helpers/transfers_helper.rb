# frozen_string_literal: true

module TransfersHelper
  # Duplicate on one row of a transfer between two accounts (payments) or two
  # ledgers (ledger_books, staff_ledger_books): this module's transfer form,
  # filled from it (DuplicatesTransfer). nil for a row that is not part of a
  # live transfer, or for a user the list's Transfer button is not shown to.
  def duplicate_transfer_path(record)
    return unless record.part_of_transfer? && !record.deleted?
    return unless check_can_create(@module_permission) && current_user&.company_type != 'jr'

    v2_route("transfer_v2_#{@pos_setting_sys_type_downcase}_#{@table_name}_path", duplicate: true, id: record.id)
  end

  # The same, as an item of a row's menu (shared/crm_row_menu's extra_items).
  def duplicate_transfer_menu_item(record)
    path = duplicate_transfer_path(record) or return
    { label: 'Duplicate transfer', icon: 'fa-copy', path: path }
  end
end
