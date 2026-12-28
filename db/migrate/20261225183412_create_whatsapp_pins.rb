# frozen_string_literal: true

# What a company pinned in its WhatsApp chats (WhatsappPin): chats at the top
# of the list, and messages at the top of a chat. Everyone sees the same pins.
#
# Pinned chats were one user's own before, in storage/whatsapp/pinned/<instance>.json:
# { user id => [{ "jids" => [...], "at" => unix time }] }. They are brought over.
#
# Central database, like whatsapp_numbers, keyed by the tenant's connection key
# (`company`). Guarded, so running it against a tenant by mistake, or twice,
# is harmless.
class CreateWhatsappPins < ActiveRecord::Migration[7.1]
  def up
    return if table_exists?(:whatsapp_pins)

    create_table :whatsapp_pins, charset: 'utf8mb4', collation: 'utf8mb4_unicode_ci' do |t|
      t.string :company, null: false
      t.string :instance, null: false
      t.string :message_id, limit: 128 # nil: the chat itself is pinned
      t.text :jids, null: false        # JSON, every address of the chat
      t.string :body, limit: 300
      t.string :author, limit: 100
      t.boolean :from_me, default: false, null: false
      t.datetime :sent_at
      t.integer :pinned_by_id
      t.string :pinned_by_name, limit: 100
      t.datetime :pinned_at, null: false
      t.timestamps
    end
    add_index :whatsapp_pins, %i[instance message_id], name: 'index_whatsapp_pins_on_instance_and_message_id'
    bring_over_files if table_exists?(:whatsapp_numbers)
  end

  def down
    drop_table :whatsapp_pins, if_exists: true
  end

  private

  def bring_over_files
    select_rows('SELECT instance, company FROM whatsapp_numbers').each do |instance, company|
      file = Rails.root.join('storage', 'whatsapp', 'pinned', "#{instance.to_s.gsub(/[^A-Za-z0-9_-]/, '')}.json")
      next unless File.file?(file)

      bring_over(JSON.parse(File.read(file)), instance, company)
    rescue JSON::ParserError, SystemCallError => e
      say "pins of #{instance} not brought over: #{e.message}"
    end
  end

  # A chat two users had pinned becomes one pin.
  def bring_over(users, instance, company)
    kept = []
    users.each do |user_id, pins|
      Array(pins).each do |pin|
        jids = Array(pin['jids']).map(&:to_s)
        next if jids.empty? || kept.any? { |other| other.intersect?(jids) }

        kept << jids
        at = quote(Time.at(pin['at'].to_i).utc.to_fs(:db))
        execute(<<~SQL.squish)
          INSERT INTO whatsapp_pins (company, instance, jids, pinned_by_id, pinned_at, created_at, updated_at)
          VALUES (#{quote(company)}, #{quote(instance)}, #{quote(jids.to_json)}, #{user_id.to_i}, #{at}, #{at}, #{at})
        SQL
      end
    end
  end
end
