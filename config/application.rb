require_relative 'boot'

require 'rails/all'
require "active_storage/engine"
# Require the gems listed in Gemfile, including any gems
# you've limited to :test, :development, or :production.
Bundler.require(*Rails.groups)

module Pos
  class Application < Rails::Application
    # Settings in config/environments/* take precedence over those specified here.
    # Application configuration should go into files in config/initializers
    # -- all .rb files in that directory are automatically loaded.
    # config.middleware.use ActionDispatch::Session::ActiveRecordStore

    # deliver_later's default queue is `mailers`, which config/sidekiq.yml never
    # lists -- nothing ever processed it. The report emails whose PDFs render in
    # Sidekiq (PendingPdf) go through deliver_later, so they use `default`.
    # (Not by adding `mailers` to sidekiq.yml: that would also send whatever
    # stale mail has piled up there.)
    config.action_mailer.deliver_later_queue_name = :default

    # Locales
    config.i18n.load_path += Dir[Rails.root.join('config', 'locales', '**', '*.{rb,yml}')]

    # Autoload paths
    config.assets.paths << Rails.root.join("app", "assets", "fonts")
  end
end
