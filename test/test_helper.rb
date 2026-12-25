# frozen_string_literal: true

# Minitest, as Rails ships it (no extra gems). Runs against the `test`
# database in config/database.yml (moc_taxi_test): the structure of the
# development database, without its rows. db/schema.rb is missing tables, so
# after a migration refresh it from development instead:
#
#   mysqldump --no-data moc_taxi_development | mysql moc_taxi_test
#   DISABLE_SPRING=1 bin/rails test test/integration
#   DISABLE_SPRING=1 bin/rails test test/services test/models
#
# (Two runs: both folders have a WhatsappInboxTest.)
#
# Spring refuses the test environment (it has reloading off), hence
# DISABLE_SPRING. There are no fixtures: each test builds the rows it needs
# with the helpers in test/support, inside the transaction every test is
# rolled back in.
ENV['RAILS_ENV'] ||= 'test'
require_relative '../config/environment'
require 'rails/test_help'

Dir[File.join(__dir__, 'support', '**', '*.rb')].sort.each { |file| require file }

module ActiveSupport
  class TestCase
    include ActiveJob::TestHelper

    # The WhatsApp code's own cache (WhatsappCache) outlives company
    # switches, so nothing else empties it between tests. Its own folder
    # (tmp/whatsapp_cache_test), so clearing it touches nothing else.
    setup { WhatsappCache.store.clear }
  end
end
