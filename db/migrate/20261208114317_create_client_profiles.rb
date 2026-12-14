# frozen_string_literal: true

# Client profiles for the public product sites (ClientProfile): the businesses
# we are the tech partner of, written by developers under Developer Tools →
# Client profiles and read at /clients on shop., crm. and food.
#
# Central database, like blog_posts: the landing pages belong to no company and
# visitors are not signed in. utf8mb4 for pasted text and emoji. Guarded, so
# running it against a tenant by mistake, or twice, is harmless.
class CreateClientProfiles < ActiveRecord::Migration[7.1]
  def up
    return if table_exists?(:client_profiles)

    create_table :client_profiles, charset: 'utf8mb4', collation: 'utf8mb4_unicode_ci' do |t|
      t.string :name, limit: 120, null: false
      t.string :slug, limit: 160, null: false
      t.string :tagline, limit: 160
      t.string :industry, limit: 80
      t.string :summary, limit: 300
      t.text :body, size: :medium
      t.string :logo_url, limit: 500
      t.string :cover_image_url, limit: 500
      t.string :website_url, limit: 500
      t.string :location, limit: 200
      t.string :map_url, limit: 500
      # { "facebook" => "https://…", … } -- only the filled ones (ClientProfile::SOCIAL_PLATFORMS).
      t.json :social_links
      t.string :services, limit: 300
      t.date :client_since
      t.string :quote, limit: 600
      t.string :quote_name, limit: 80
      t.string :quote_role, limit: 80
      t.string :site, limit: 10, null: false, default: 'all'
      t.string :status, limit: 10, null: false, default: 'draft'
      t.boolean :featured, null: false, default: false
      t.integer :position, null: false, default: 0
      t.integer :created_by_id
      t.integer :updated_by_id
      t.timestamps
    end
    add_index :client_profiles, :slug, unique: true
    add_index :client_profiles, %i[status site]
  end

  def down
    drop_table :client_profiles, if_exists: true
  end
end
