# frozen_string_literal: true

# Central WhatsApp tables (WhatsappSetting, WhatsappNumber, …) live on the
# primary DB for the env (see WhatsappSetting.establish_connection). Migration
# versions can be "up" in schema_migrations while tables are missing if the DB
# was restored from an old dump or versions were recorded without running.
namespace :whatsapp do
  desc 'Create central WhatsApp tables on the primary DB if they are missing (idempotent)'
  task ensure_schema: :environment do
    connection = WhatsappSetting.connection
    db = connection.current_database
    paths = Dir[Rails.root.join('db/migrate/*whatsapp*.rb')].sort

    if paths.empty?
      puts 'No WhatsApp migrations found.'
      next
    end

    paths.each do |path|
      load path
      class_name = File.basename(path, '.rb').sub(/\A\d+_/, '').camelize
      migration = class_name.constantize.new
      migration.singleton_class.define_method(:connection) { connection }
      migration.up
    end

    puts "WhatsApp schema ensured on #{db} (#{paths.size} migrations)."
  end
end