# Gives every user a `purchases` and a `sales_invoices` permission row.
#
# check_access looks the row up by controller_name and calls is_hidden on it,
# so a user with no row gets a 500 (undefined method `is_hidden' for nil) on
# /purchases and /sales_invoices. Rows are only created by
# User#create_user_permission when the user is created: `purchases` joined that
# list after most users existed, and `sales_invoices` was never in it.
#
# Both screens replace the legacy purchase_sale_details pages, so a user's
# flags are copied from their purchase_sale_details row when they have one —
# a user an admin kept out of purchases stays out. Anyone without that row gets
# the same role defaults create_user_permission uses.
class BackfillPurchaseAndSalesInvoicePermissions < ActiveRecord::Migration[6.1]
  MODULES = %w[purchases sales_invoices].freeze
  SOURCE_MODULE = 'purchase_sale_details'
  FLAGS = %w[can_create can_read can_update can_delete can_accessed is_hidden
             can_download_pdf can_download_csv can_send_email can_import_export].freeze

  def up
    return unless defined?(User) && defined?(UserPermission)

    # Users/permissions live on the primary connection (same as
    # 20260811161000_backfill_complaint_permissions).
    User.establish_connection(Rails.env.to_sym)
    UserPermission.establish_connection(Rails.env.to_sym)

    User.find_each do |user|
      source = UserPermission.find_by(user_id: user.id, module: SOURCE_MODULE)

      MODULES.each do |mod|
        next if UserPermission.exists?(user_id: user.id, module: mod)

        flags = source ? source.attributes.slice(*FLAGS) : role_defaults(user)
        UserPermission.create!(flags.merge('module' => mod, 'user_id' => user.id))
      end
    end
  end

  def down
    # Rows for these modules can also come from create_user_permission, so
    # there is no telling the backfilled ones apart.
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
