# frozen_string_literal: true

# The chats a company archived in its WhatsApp dock (WhatsappArchivedChat).
# They were in storage/whatsapp/archived/<instance>.json before
# ({ jid => unix time }) and are brought over.
#
# Central database, like whatsapp_numbers, keyed by the tenant's connection key
# (`company`). Guarded, so running it against a tenant by mistake, or twice,
# is harmless.
class CreateWhatsappArchivedChats < ActiveRecord::Migration[7.1]
  def up
    return if table_exists?(:whatsapp_archived_chats)

    create_table :whatsapp_archived_chats, charset: 'utf8mb4', collation: 'utf8mb4_unicode_ci' do |t|
      t.string :company, null: false
      t.string :instance, null: false
      t.text :jids, null: false # JSON, every address of the chat
      t.integer :archived_by_id
      t.string :archived_by_name, limit: 100
      t.datetime :archived_at, null: false
      t.timestamps
    end
    add_index :whatsapp_archived_chats, :company, name: 'index_whatsapp_archived_chats_on_company'
    bring_over_files if table_exists?(:whatsapp_numbers)
  end

  def down
    drop_table :whatsapp_archived_chats, if_exists: true
  end

  private

  # One row an address: the file does not say which belong to one chat, and
  # any of them finds it.
  def bring_over_files
    select_rows('SELECT instance, company FROM whatsapp_numbers').each do |instance, company|
      file = Rails.root.join('storage', 'whatsapp', 'archived', "#{instance.to_s.gsub(/[^A-Za-z0-9_-]/, '')}.json")
      next unless File.file?(file)

      JSON.parse(File.read(file)).each do |jid, ts|
        at = quote(Time.at(ts.to_i).utc.to_fs(:db))
        execute(<<~SQL.squish)
          INSERT INTO whatsapp_archived_chats (company, instance, jids, archived_at, created_at, updated_at)
          VALUES (#{quote(company)}, #{quote(instance)}, #{quote([jid].to_json)}, #{at}, #{at}, #{at})
        SQL
      end
    rescue JSON::ParserError, SystemCallError => e
      say "archived chats of #{instance} not brought over: #{e.message}"
    end
  end
end
