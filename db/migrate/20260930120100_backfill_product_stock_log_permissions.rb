# Gives every user a `product_stock_logs` permission row, for the Stock Logs
# page under Products.
#
# check_access looks the row up by controller_name and calls is_hidden on it,
# so a user with no row gets a 500 on /product_stock_logs. Rows are otherwise
# only created by User#create_user_permission when a user is created.
#
# Flags are copied from the user's `products` row — whoever may see products
# may see how their stock moved — so a user an admin kept out of products stays
# out. Anyone without that row gets the role defaults create_user_permission
# uses. A nil is_hidden is written as false: check_access treats nil as
# visible, but the sidebar's check_is_hidden_by_module needs an explicit false.
class BackfillProductStockLogPermissions < ActiveRecord::Migration[6.1]
  MODULE = 'product_stock_logs'
  SOURCE_MODULE = 'products'
  FLAGS = %w[can_create can_read can_update can_delete can_accessed is_hidden
             can_download_pdf can_download_csv can_send_email can_import_export].freeze

  def up
    return unless defined?(User) && defined?(UserPermission)

    # Users/permissions live on the primary connection (same as
    # 20260929130100_backfill_settlement_permissions).
    User.establish_connection(Rails.env.to_sym)
    UserPermission.establish_connection(Rails.env.to_sym)

    User.find_each do |user|
      next if UserPermission.exists?(user_id: user.id, module: MODULE)

      source = UserPermission.find_by(user_id: user.id, module: SOURCE_MODULE)
      flags = source ? source.attributes.slice(*FLAGS) : role_defaults(user)
      flags['is_hidden'] = false if flags['is_hidden'].nil?
      UserPermission.create!(flags.merge('module' => MODULE, 'user_id' => user.id))
    end
  end

  def down
    # Rows for this module also come from create_user_permission, so there is
    # no telling the backfilled ones apart.
  end

  private

  def role_defaults(user)
    flags = if user.super_admin? || user.developer?
              { can_create: true, can_read: true, can_update: true, can_delete: true }
            elsif user.admin?
              { can_create: true, can_read: true, can_update: true, can_delete: false }
            elsif user.visitor?
              { can_create: false, can_read: true, can_update: false, can_delete: false }
            else
              { can_create: true, can_read: true, can_update: false, can_delete: false }
            end
    flags.merge(is_hidden: false).stringify_keys
  end
end
