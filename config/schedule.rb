# Use this file to easily define all of your cron jobs.
#
# It's helpful, but not entirely necessary to understand cron before proceeding.
# http://en.wikipedia.org/wiki/Cron

# Example:
#
# set :output, "/path/to/my/cron_log.log"
#
# every 2.hours do
#   command "/usr/bin/some_great_command"
#   runner "MyModel.some_method"
#   rake "some:great:rake:task"
# end
#
# every 4.days do
#   runner "OrderItem.prune_old_records"
# end

# Learn more: http://github.com/javan/whenever
env :PATH, ENV['PATH']
env :GEM_PATH, ENV['GEM_PATH']
env :GEM_HOME, ENV['GEM_HOME']
set :output, {:error => 'log/error.log', :standard => 'log/cron.log'}

every '30 3 * * *' do
  puts "Stock Dump at 3:30 AM"
  rake 'db:stockcron'
end

# The nightly database backup is scheduled in Sidekiq now (DbBackupJob, time,
# companies and the S3 bucket on Developer Tools > Backup Settings; 03:00 and
# the same companies by default), not here. Don't add `rake db:backup` back:
# both would dump every database each night.

# every :day, at: '1:00 am' do
#   puts 'Send file test'
#   rake 'db:filesend'
# end

# For Report Files
every :day, at: '04:30 am' do
  puts 'Send file test'
  rake 'db:report_files_save_daily'
end

# every :day, at: '8:00 am' do
#   puts 'Send file test'
#   rake 'db:send_report_files_daily'
# end

# every '0 0 * * MON' do
#   puts 'Send file test'
#   rake 'db:report_files_save_weekly'
# end

# every '0 8 * * MON' do
#   puts 'Send file test'
#   rake 'db:send_report_files_weekly'
# end

# every '0 0 1 * *' do
#   puts 'Send file test'
#   rake 'db:report_files_save_monthly'
# end

# every '0 8 1 * *' do
#   puts 'Send file test'
#   rake 'db:send_report_files_monthly'
# end

# # For Log Files

every :day, at: '4:00 am' do
  puts 'Send file test'
  rake 'db:logs_files_save_daily'
end

# Runs after the nightly dump (03:00) and both report tasks (04:00, 04:30), so
# it never deletes something generated minutes earlier. Without this, shared/
# grows without bound -- it reached 66 GB on the previous server.
every :day, at: '5:00 am' do
  puts 'Prune old dumps and reports'
  rake 'db:prune_artifacts'
end

# The 09:00 daily report email is scheduled in Sidekiq (sidekiq-cron, see
# config/initializers/sidekiq.rb), not here. Don't add it here too: both would run.

# PDF/CSV exports are kept for a week (ExportStore::RETENTION), then deleted --
# the private store, its job files, and anything left in the old public/pdfs
# and public/csvs. A separate entry from the one above: db:prune_artifacts is
# not defined in lib/tasks, so that cron line fails every night, and it must
# not take this down with it.
every :day, at: '5:15 am' do
  rake 'exports:prune'
end

# Empties log/production.log every two days, keeping the previous one as
# production.log.1.gz (lib/tasks/logs.rake). 21:00 server time (UTC) is 2 am in
# Pakistan, when nobody is using the app. A looping request once grew the log
# to 19 GB in a day.
every '0 21 */2 * *' do
  rake 'logs:rotate'
end

# The 09:00 daily report email is scheduled in Sidekiq (sidekiq-cron, see
# config/initializers/sidekiq.rb), not here. Don't add it back: both would run.

# every :day, at: '4:00 am' do
#   puts 'Send file test'
#   rake 'db:send_logs_files_daily'
# end

# every '0 0 * * MON' do
#   puts 'Send file test'
#   rake 'db:logs_files_save_weekly'
# end

# every '0 8 * * MON' do
#   puts 'Send file test'
#   rake 'db:send_logs_files_weekly'
# end

# every '0 0 1 * *' do
#   puts 'Send file test'
#   rake 'db:logs_files_save_monthly'
# end

# every '0 8 1 * *' do
#   puts 'Send file test'
#   rake 'db:send_logs_files_monthly'
# end

# every :day, at: '4:00 am' do
#   puts 'Send file test'
#   rake 'db:follow_ups_notify'
# end

# every :day, at: '4:00 am' do
#   puts 'Delete pdf files'
#   rake "pdf:delete"
# end

# every 1.hour do
#   puts 'Balance adjustment'
#   rake 'db:balance_adjustment'
# end
