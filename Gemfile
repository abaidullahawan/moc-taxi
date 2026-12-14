source 'https://rubygems.org'

ruby '~> 3.2.2'

# Bundle edge Rails instead: gem 'rails', github: 'rails/rails'
gem 'rails', '~> 7.1.6'
# Rails 7 no longer depends on sprockets-rails implicitly - it must be declared
gem 'sprockets-rails', '~> 3.5'
# Use mysql2 as the database for Active Record
gem 'mysql2', '~> 0.5.7'
# Use Puma as the app server
gem 'puma', '~> 6.6'
# Pinned to Rack 2: Rack 3 changes response-body/header semantics and this app
# still runs the classic sprockets + Passenger stack. Lift once 7.1 is stable.
gem 'rack', '~> 2.2'
# Use SCSS for stylesheets (sass-rails 5 is Rails <6 only; sassc-rails is the
# supported sprockets 4 path and is what bootstrap 4.6 depends on)
gem 'sassc-rails', '~> 2.1'
# Tailwind, built through Bundler rather than a package.json/npm script, so the
# toolchain is versioned with the app and needs no Node on deploy targets.
# tailwindcss-ruby vendors the standalone binary; tailwindcss-rails adds the
# rake tasks (tailwindcss:build / :watch).
#
# The four entry points under app/assets/tailwind are built via
# `bin/rails tailwind:build` (see lib/tasks/tailwind.rake) into
# app/assets/builds, which sprockets then serves.
gem 'tailwindcss-rails', '~> 4.4'
# Use Uglifier as compressor for JavaScript assets
gem 'uglifier', '>= 1.3.0'
# Use CoffeeScript for .coffee assets and views (65 .coffee files still in app/assets)
gem 'coffee-rails', '~> 5.0'
# See https://github.com/rails/execjs#readme for more supported runtimes
# gem 'therubyracer', platforms: :ruby
gem 'mini_magick', '~> 4.12'

# Use jquery as the JavaScript library
gem 'jquery-rails', '~> 4.6'
# Was pulled in transitively by rails_admin; application.js requires 'jquery-ui'
# directly, so it needs declaring now that rails_admin is gone.
gem 'jquery-ui-rails', '~> 7.0'

gem 'mapbox-sdk', '~> 2.3'

# gem "skylight"

gem 'geocoder', '~> 1.8'

gem 'gmaps4rails', '~> 2.1'

gem 'momentjs-rails', '~> 2.29' # dependency of daterangepicker

gem 'bootstrap-daterangepicker-rails', '~> 3.0'
# Turbolinks makes navigating your web application faster. Read more: https://github.com/turbolinks/turbolinks
gem 'turbolinks', '~> 5.2'
# Build JSON APIs with ease. Read more: https://github.com/rails/jbuilder
gem 'jbuilder', '~> 2.15'
# Action Cable's Redis adapter (config/cable.yml, production) needs the redis
# gem itself; sidekiq only brings redis-client. Without it the first WebSocket
# (the WhatsApp dock's live updates) fails with "redis is not part of the bundle".
gem 'redis', '>= 4', '< 6'
# Use ActiveModel has_secure_password
# gem 'bcrypt', '~> 3.1.7'
# NOTE: private fork - must be updated for Rails 7.1 on the fork itself before this bundles
gem 'paper_trail', git: 'https://mhussain654gmail@bitbucket.org/mhussain654gmail/paper_trail.git', branch: 'master'
# Use Capistrano for deployment
# gem 'capistrano-rails', group: :development

group :development, :test do
  # Call 'byebug' anywhere in the code to stop execution and get a debugger console
  gem 'byebug', '~> 13.0', platform: :mri
end

group :development do
  # Access an IRB console on exception pages or by using <%= console %> anywhere in the code.
  gem 'web-console', '~> 4.2.1' # 4.3 requires railties >= 8.0
  gem 'listen', '~> 3.10'
  # Spring speeds up development by keeping your application running in the background. Read more: https://github.com/rails/spring
  gem 'spring', '~> 4.7'
  gem 'spring-watcher-listen', '~> 2.1'
  gem 'pry', '~> 0.15'
end

group :production do
  gem 'bugsnag', '~> 6.30'
end

gem 'cancancan', '~> 3.6'
gem 'role_model', '~> 0.8.2'
# Windows does not include zoneinfo files, so bundle the tzinfo-data gem
gem 'tzinfo-data', platforms: [:mingw, :mswin, :x64_mingw, :jruby]

# Bootstrap 5. Pulls popper_js >= 2.11.8 automatically (BS5 dropped the jQuery
# dependency; jquery-rails stays because the rest of the app still uses it).
gem 'bootstrap', '~> 5.3.8'

gem 'devise', '~> 4.9.4'

# Bot protection: login throttles, crawler and scanner blocks
# (config/initializers/rack_attack.rb).
gem 'rack-attack', '~> 6.7'

# rails_admin removed: 2.2.1 hard-caps at `rails < 7` and blocks this upgrade.
# It was never mounted (no route, no initializer, no usage). rails_admin 3.x
# requires turbo-rails, which conflicts with the 696 turbolinks call sites.
# gem 'rails_admin'
# Capped at 5.4.x: bootstrap_form 5.5+ requires actionpack >= 7.2. 5.4 is the
# newest Bootstrap-5 release that still supports Rails 7.1.
gem 'bootstrap_form', '~> 5.4.0'

gem 'bootstrap-table-rails', '~> 1.20'

gem 'cocoon', '~> 1.2.15'
# search - capped at 4.3.x: ransack 4.4+ requires activerecord >= 7.2
gem 'ransack', '~> 4.3.0'
# pagination
gem 'kaminari', '~> 1.2.2'

gem 'public_activity', '~> 3.0'

# bulk_insert removed: unmaintained, no call sites in app/ or lib/, and it
# monkeypatches ActiveRecord in ways that are untested on 7.1.
# gem 'bulk_insert'
gem 'activerecord-import', '~> 2.2'

# PDF
gem 'wicked_pdf', '~> 2.8.2'
gem 'wkhtmltopdf-binary', '~> 0.12.6'
gem 'data-confirm-modal', '~> 1.6'

# image_processing held at 1.x - Rails 7.1 ActiveStorage expects `~> 1.2`,
# and 1.x is the line that pairs with mini_magick 4.x
gem 'image_processing', '~> 1.12'
gem 'aws-sdk-s3', require: false

# Capistrano
gem 'capistrano', '~> 3.20'
gem 'capistrano-rails', '~> 1.7'
gem 'capistrano-passenger', '~> 0.2.1'
gem 'capistrano-rbenv', '~> 2.2'

# net-ssh 6.x calls `rsa#set_key=`, which OpenSSL 3.0 made immutable, so every
# deploy dies parsing an RSA entry in known_hosts:
#
#   OpenSSL::PKey::PKeyError: rsa#set_key= is incompatible with OpenSSL 3.0
#
# 7.x uses the supported constructor. net-scp must move with it: 3.0.0 declares
# `net-ssh < 7.0.0` and is what pinned net-ssh to 6.1.0 in the first place.
gem 'net-ssh', '~> 7.2'
gem 'net-scp', '~> 4.0'

# sshkit < 1.22 references Base64 in netssh/known_hosts.rb without requiring it.
# net-ssh 6.x happened to load base64 transitively; 7.x does not, so parsing a
# hashed (|1|...) known_hosts entry raised:
#
#   NameError: uninitialized constant SSHKit::Backend::Netssh::KnownHostsKeys::Base64
#
# 1.25.1 requires base64 explicitly.
gem 'sshkit', '~> 1.25'

# net-ssh cannot read ed25519 keys without these -- it raises NotImplementedError
# while enumerating ~/.ssh identities, even when a different key is the one that
# actually authenticates. Both are the versions net-ssh's own error message asks
# for. See https://github.com/net-ssh/net-ssh/issues/565
gem 'ed25519', '>= 1.2', '< 2.0'
gem 'bcrypt_pbkdf', '>= 1.0', '< 2.0'

gem 'request_store', '~> 1.7'

gem 'whenever', '~> 1.1', require: false

gem 'barby', '~> 0.7'

# rqrcode 2.x pairs with rqrcode_core 1.x (3.x/2.x is the other valid pair, but
# changes the renderer API used in the qrcode views)
gem 'rqrcode_core', '~> 1.2'
gem 'rqrcode', '~> 2.2'

gem 'config', '~> 5.6'

gem 'httparty', '~> 0.24'

# Capped at 7.x: sidekiq 8 requires rack >= 3.2, which Rails 7.1 does not support
gem 'sidekiq', '~> 7.3'
# Pinned to 2.x: connection_pool 3.0 changed TimedStack#pop's timeout from a
# positional to a keyword argument, but sidekiq 7.3.9 still calls it positionally
# (scheduled.rb:226, `@sleeper.pop(total)`). Sidekiq's own gemspec only asks for
# >= 2.3.0, so bundler happily resolved 3.0.2 and the scheduler thread died with
# "ArgumentError: wrong number of arguments (given 1, expected 0)" on every boot
# -- silently disabling all scheduled and retried jobs. Unpin when moving to a
# sidekiq that supports connection_pool 3.
gem 'connection_pool', '~> 2.5'
gem 'capistrano-sidekiq', '~> 3.2'
gem 'sshkit-sudo', '~> 0.1'

gem 'activerecord-session_store', '~> 2.3'
gem 'sidekiq-limit_fetch', '~> 4.4'
# Recurring jobs inside Sidekiq (config/initializers/sidekiq.rb), e.g. the
# 09:00 daily report email. Sidekiq 7 OSS has no scheduler of its own.
gem 'sidekiq-cron', '~> 2.3'
# Browser push notifications (WebPushNotifier), e.g. "a lead was assigned to
# you". Signs with the VAPID keys in ENV; no third-party push service account.
gem 'web-push', '~> 3.1'
# web-push only needs >= 3.0; without this bundler pulls openssl 4.x, a native
# build that replaces Ruby 3.2's bundled 3.1 for every HTTPS call in the app.
gem 'openssl', '~> 3.1'
gem 'terser', '~> 1.2'

gem 'countries', '~> 8.1'
gem 'paranoia', '~> 3.1'
gem 'keepr', '~> 0.9'

# NOTE: Bootstrap 4-only widget (tempus dominus 4). It will render broken against
# Bootstrap 5 and needs replacing - see the 53 datetimepicker call sites.
gem 'bootstrap4-datetime-picker-rails', '~> 0.3.1'

gem 'inline_svg', '~> 1.10'

# Database browser / SQL console at /rails/db. Mounted manually in routes.rb
# behind a developer-role check (config/initializers/rails_db.rb).
gem 'rails_db', '~> 2.5'

# Leads import reads Excel/OpenOffice files (.xlsx/.xlsm/.ods via roo, .xls
# via roo-xls) as well as CSV - see app/services/lead_import_file.rb.
# roo 3+ needs Ruby 3.3.
gem 'roo', '~> 2.10'
gem 'roo-xls', '~> 2.0'
