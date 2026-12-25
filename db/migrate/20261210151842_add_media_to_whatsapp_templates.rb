# frozen_string_literal: true

# A photo or PDF on a saved WhatsApp reply (WhatsappTemplate): picking the
# template in the chat dock attaches it, with the template's text as caption.
#
#   media_data  the file itself (LONGBLOB; the app keeps it to WhatsappTemplate::MAX_MEDIA).
#               Kept in the row rather than Active Storage: templates live in
#               the central database, and every app server can read it.
#   media_name  its file name, as uploaded
#   media_type  image/jpeg, image/png, image/webp or application/pdf, read
#               from the file's bytes
#   media_size  bytes
#
# Central database, like whatsapp_templates. Guarded, so running it against
# a tenant by mistake, or twice, is harmless.
class AddMediaToWhatsappTemplates < ActiveRecord::Migration[7.1]
  def up
    return unless table_exists?(:whatsapp_templates)
    return if column_exists?(:whatsapp_templates, :media_data)

    add_column :whatsapp_templates, :media_data, :binary, limit: 16.megabytes
    add_column :whatsapp_templates, :media_name, :string
    add_column :whatsapp_templates, :media_type, :string, limit: 100
    add_column :whatsapp_templates, :media_size, :integer
  end

  def down
    return unless table_exists?(:whatsapp_templates)

    %i[media_size media_type media_name media_data].each do |column|
      remove_column :whatsapp_templates, column, if_exists: true
    end
  end
end
