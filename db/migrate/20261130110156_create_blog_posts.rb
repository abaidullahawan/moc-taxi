# frozen_string_literal: true

# Blog posts for the public product sites (BlogPost): written by developers
# under Developer Tools → Blog posts, read at /blogs on shop., crm. and food.
#
# Central database: the landing pages belong to no company, and visitors are
# not signed in. utf8mb4, since posts are where emoji and pasted text live.
# Guarded, so running it against a tenant by mistake, or twice, is harmless.
class CreateBlogPosts < ActiveRecord::Migration[7.1]
  def up
    return if table_exists?(:blog_posts)

    create_table :blog_posts, charset: 'utf8mb4', collation: 'utf8mb4_unicode_ci' do |t|
      t.string :title, limit: 150, null: false
      t.string :slug, limit: 160, null: false
      t.string :excerpt, limit: 300
      t.text :body, size: :medium, null: false
      t.string :cover_image_url, limit: 500
      t.string :site, limit: 10, null: false, default: 'all'
      t.string :status, limit: 10, null: false, default: 'draft'
      t.datetime :published_at
      t.string :author_name, limit: 80
      t.integer :created_by_id
      t.integer :updated_by_id
      t.timestamps
    end
    add_index :blog_posts, :slug, unique: true
    add_index :blog_posts, %i[status site published_at]
  end

  def down
    drop_table :blog_posts, if_exists: true
  end
end
