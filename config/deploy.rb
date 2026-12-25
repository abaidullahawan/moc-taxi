# config valid for current version and patch releases of Capistrano
lock "~> 3.20.1"

set :application, "moc-taxi"
set :repo_url, "git@github.com:abaidullahawan/moc-taxi.git"

# A deploy has silent stretches of several minutes (assets:precompile, Sidekiq
# booting). Something on the network path drops a connection that quiet: the
# server's reply never arrives, and cap waits forever with no error. A
# keepalive every 30 seconds keeps the connection in use. SSHKit merges this
# with the server's own ssh_options in config/deploy/production.rb.
set :ssh_options, keepalive: true, keepalive_interval: 30

# Deploy to the user's home directory
set :deploy_to, "/home/deploy/#{fetch :application}"

# tmp/assets_cache: Sprockets' cache (config/initializers/assets.rb), shared so
# each assets:precompile reuses the last one's work.
append :linked_dirs, 'storage','log', 'tmp/pids', 'tmp/cache', 'tmp/assets_cache', 'tmp/sockets', 'vendor/bundle', '.bundle', 'public/system', 'public/uploads'

# Only keep the last 5 releases to save disk space
set :keep_releases, 2

# Optionally, you can symlink your database.yml and/or secrets.yml file from the shared directory during deploy
# This is useful if you don't want to use ENV variables
append :linked_files, 'config/database.yml', 'config/secrets.yml', 'config/storage.yml'

set :passenger_restart_with_touch, true
# Default branch is :master
# ask :branch, `git rev-parse --abbrev-ref HEAD`.chomp
set :branch, 'main'

# capistrano-sidekiq's hooks run only on servers with this role. The unit is
# the deploy user's own systemd service, reading the same env file as Passenger.
set :sidekiq_roles, :app
set :sidekiq_service_unit_env_files, -> { ["#{shared_path}/moc-taxi.env"] }

# Passenger boots lazily after a restart, so without this the first visitor
# waits for it. Make that request here, and fail the deploy if it fails.
namespace :deploy do
  desc 'Boot the app before real traffic reaches it'
  task :warm_up do
    on roles(:app) do
      execute :curl, '--silent', '--show-error', '--fail', '--output', '/dev/null',
              '--max-time', '300', '--retry', '3', '--retry-all-errors',
              '--write-out', "'warm-up: HTTP %{http_code} in %{time_total}s\\n'",
              'http://127.0.0.1/users/sign_in'
    end
  end
end
after 'deploy:finished', 'deploy:warm_up'
after 'deploy:warm_up', 'sidekiq:wait_started'

# Default deploy_to directory is /var/www/my_app_name
# set :deploy_to, "/var/www/my_app_name"

# Default value for :format is :airbrussh.
# set :format, :airbrussh

# You can configure the Airbrussh format using :format_options.
# These are the defaults.
# set :format_options, command_output: true, log_file: "log/capistrano.log", color: :auto, truncate: :auto

# Default value for :pty is false
# set :pty, true

# Default value for :linked_files is []
# append :linked_files, "config/database.yml"

# Default value for linked_dirs is []
# append :linked_dirs, "log", "tmp/pids", "tmp/cache", "tmp/sockets", "public/system"

# Default value for default_env is {}
# set :default_env, { path: "/opt/ruby/bin:$PATH" }

# Default value for local_user is ENV['USER']
# set :local_user, -> { `git config user.name`.chomp }

# Default value for keep_releases is 5
# set :keep_releases, 5

# Uncomment the following to require manually verifying the host key before first deploy.
# set :ssh_options, verify_host_key: :secure
