# frozen_string_literal: true

# The WhatsApp dock's Status tab was taken out again: drops what
# AddWhatsappStatusesAndPhoneCalls made for it. The calls' columns stay.
#
# Central database. Guarded, so running it against a tenant, or twice, is harmless.
class RemoveWhatsappStatuses < ActiveRecord::Migration[7.1]
  def up
    drop_table :whatsapp_statuses, if_exists: true
    return unless table_exists?(:whatsapp_numbers) && column_exists?(:whatsapp_numbers, :show_statuses)

    remove_column :whatsapp_numbers, :show_statuses
  end

  # Nothing to bring back: no code uses them.
  def down; end
end
