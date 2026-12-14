# The Stock Logs permission (20260930120100) was backfilled with each user's
# `products` flags, is_hidden included. Where a tenant hides the `products`
# module while its users still work with Stock Detail and raw items, that kept
# Stock Logs out of the sidebar (check_is_hidden_by_module needs an explicit
# false) — and the permissions grid only shows its Hidden column with
# ?hidden=true, so the row still looked enabled there.
#
# Shows Stock Logs to every user who can see Products, Stock Detail or raw
# items. Setting updated_at also moves the sidebar's cache key (keyed on the
# user's newest permission row), so the menu picks the change up at once
# rather than when its 12-hour cache expires.
class ShowProductStockLogsInMenu < ActiveRecord::Migration[6.1]
  MODULE = 'product_stock_logs'
  STOCK_MODULES = %w[products product_stocks items].freeze

  def up
    return unless defined?(UserPermission)

    # Users/permissions live on the primary connection (see 20260930120100).
    UserPermission.establish_connection(Rails.env.to_sym)

    user_ids = UserPermission.where(module: STOCK_MODULES, is_hidden: false).distinct.pluck(:user_id)
    UserPermission.where(module: MODULE, user_id: user_ids, is_hidden: [true, nil])
                  .update_all(is_hidden: false, updated_at: Time.current)
  end

  def down
    # Which rows were hidden before cannot be told apart afterwards.
  end
end
