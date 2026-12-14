# config/initializers/sidekiq.rb
#
# Sidekiq 7 removed the public `options` reader on Sidekiq::Config -- it only
# delegates [], []=, fetch, key?, has_key?, merge! and dig to its internal hash.
# The previous `config.options[:fetch] = Sidekiq::LimitFetch` raised
# NoMethodError and killed the worker on boot.
#
# The assignment was also unnecessary: sidekiq-limit_fetch installs its own
# fetch strategy automatically when required under Rails.
require 'sidekiq'

Sidekiq.configure_server do |config|
  Sidekiq::Queue['low'].limit      = 1
  Sidekiq::Queue['critical'].limit = 1
  # PdfExportJob (wkhtmltopdf, ~140MB and one core each): enough in parallel
  # that one long ledger does not hold up everyone else's invoice, few enough
  # not to starve the web workers on the same box.
  Sidekiq::Queue['pdf'].limit      = Integer(ENV.fetch('PDF_JOB_CONCURRENCY', 3))

  # Recurring jobs (sidekiq-cron). load_from_hash! also removes any job no
  # longer listed, so EmailSchedule.cron_hash is the whole schedule. Its time
  # and on/off come from Developer Tools > Email Settings (default 09:00); the
  # zone is part of the cron line, so the time is Pakistan time whatever the
  # server's clock says.
  config.on(:startup) do
    EmailSchedule.apply!
  end
end
