# Gives every user a `sale_settlements` and a `purchase_settlements` permission
# row, for the Damage / Settlement pages under Sales and Purchase.
#
# check_access looks the row up by controller_name and calls is_hidden on it,
# so a user with no row gets a 500 on /sale_settlements. Rows are otherwise only
# created by User#create_user_permission when a user is created.
#
# Flags are copied from the user's matching returns row — Damage / Settlement
# sits beside Sales Return / Purchase Return in the menus and posts the same
# kind of credit — so a user an admin kept out of returns stays out. Anyone
# without that row gets the role defaults create_user_permission uses.
class BackfillSettlementPermissions < ActiveRecord::Migration[6.1]
  SOURCES = { 'sale_settlements' => 'sale_returns', 'purchase_settlements' => 'purchase_returns' }.freeze
  FLAGS = %w[can_create can_read can_update can_delete can_accessed is_hidden
             can_download_pdf can_download_csv can_send_email can_import_export].freeze

  def up
    return unless defined?(User) && defined?(UserPermission)

    # Users/permissions live on the primary connection (same as
    # 20260928120000_backfill_purchase_and_sales_invoice_permissions).
    User.establish_connection(Rails.env.to_sym)
    UserPermission.establish_connection(Rails.env.to_sym)

    User.find_each do |user|
      SOURCES.each do |mod, source_module|
        next if UserPermission.exists?(user_id: user.id, module: mod)

        source = UserPermission.find_by(user_id: user.id, module: source_module)
        flags = source ? source.attributes.slice(*FLAGS) : role_defaults(user)
        UserPermission.create!(flags.merge('module' => mod, 'user_id' => user.id))
      end
    end
  end

  def down
    # Rows for these modules also come from create_user_permission, so there is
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
