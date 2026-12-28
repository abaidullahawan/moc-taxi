#!/usr/bin/env bash
# Prepares a fresh Ubuntu 24.04 VPS to run moc-taxi. Run as root; safe to
# re-run: files holding settings or secrets are never overwritten.
#
#   ssh root@SERVER 'bash -s' < config/deploy/server/provision.sh
#
# Adapted from moc-batha's script of the same name. See doc/deployment.md.
set -euo pipefail

APP=moc-taxi
SERVER_IP=${SERVER_IP:-$(hostname -I | awk '{ print $1 }')}
SERVER_TZ=Asia/Karachi
DEPLOY_USER=deploy
RUBY_VERSION=3.2.2       # .ruby-version, and :rbenv_ruby in the Capfile
BUNDLER_VERSION=${BUNDLER_VERSION:-2.4.9}
DB_USER=moc_taxi
DB_NAME=moc_taxi_production

DEPLOY_HOME=/home/$DEPLOY_USER
DEPLOY_TO=$DEPLOY_HOME/$APP
SHARED=$DEPLOY_TO/shared
ENV_FILE=$SHARED/$APP.env
NGINX_SITE=/etc/nginx/sites-available/$APP

# Phusion's signing key since September 2025. The older
# auto-software-signing-gpg-key.txt no longer verifies their repository.
PHUSION_KEY_URL=https://oss-binaries.phusionpassenger.com/auto-software-signing-gpg-key-2025.txt
PHUSION_KEY_FPR=C6F448ED4BC80A4E95257250D870AB033FB45BD1

export DEBIAN_FRONTEND=noninteractive NEEDRESTART_MODE=a
APT="apt-get -y -q -o DPkg::Lock::Timeout=300 -o Dpkg::Options::=--force-confold"

log() { printf '\n==> %s\n' "$*"; }
as_deploy() { runuser -u "$DEPLOY_USER" -- env HOME="$DEPLOY_HOME" bash -c "cd ~ && $1"; }

# Writes stdin to $1 (owned by deploy, mode $2) unless it already exists.
write_once() {
  if [[ -e $1 ]]; then cat >/dev/null; echo "kept existing $1"; return; fi
  install -o "$DEPLOY_USER" -g "$DEPLOY_USER" -m "$2" /dev/null "$1"
  cat >"$1"
  echo "wrote $1"
}

packages() {
  log "System packages"
  local key fpr
  key=$(mktemp)
  curl -fsSL "$PHUSION_KEY_URL" | gpg --dearmor --yes -o "$key"
  fpr=$(gpg --show-keys --with-colons "$key" 2>/dev/null | awk -F: '$1 == "fpr" { print $10; exit }')
  if [[ $fpr != "$PHUSION_KEY_FPR" ]]; then
    echo "Phusion key is ${fpr:-unreadable}, expected $PHUSION_KEY_FPR. Not installing it." >&2
    exit 1
  fi
  install -d -m 755 /etc/apt/keyrings
  install -m 644 "$key" /etc/apt/keyrings/phusion.gpg
  rm -f "$key"
  echo "deb [signed-by=/etc/apt/keyrings/phusion.gpg] https://oss-binaries.phusionpassenger.com/apt/passenger noble main" \
    >/etc/apt/sources.list.d/passenger.list

  $APT update
  $APT upgrade
  # nodejs: ExecJS (CoffeeScript, Terser) during assets:precompile.
  # wkhtmltopdf: the wkhtmltopdf-binary gem has no Ubuntu 24.04 build.
  $APT install git curl ca-certificates gnupg openssl cron ufw \
    build-essential autoconf bison pkg-config libssl-dev libreadline-dev \
    zlib1g-dev libyaml-dev libffi-dev libgdbm-dev libncurses-dev libgmp-dev \
    mysql-server libmysqlclient-dev redis-server nginx \
    libnginx-mod-http-passenger nodejs imagemagick \
    wkhtmltopdf fontconfig fonts-dejavu-core fonts-liberation fonts-noto-core
}

system_basics() {
  log "Time zone, swap, firewall"
  # ActiveRecord stores times in the server's local zone
  # (default_timezone = :local), so this must not change once there is data.
  timedatectl set-timezone "$SERVER_TZ"
  systemctl restart mysql cron
  if [[ -z $(swapon --show --noheadings) ]]; then
    fallocate -l 2G /swapfile && chmod 600 /swapfile && mkswap /swapfile && swapon /swapfile
    grep -q '^/swapfile ' /etc/fstab || echo '/swapfile none swap sw 0 0' >>/etc/fstab
  fi
  ufw allow 22/tcp
  ufw allow 80/tcp
  ufw allow 443/tcp
  ufw --force enable
}

deploy_user() {
  log "User $DEPLOY_USER"
  id "$DEPLOY_USER" &>/dev/null || adduser --disabled-password --gecos '' "$DEPLOY_USER"
  install -d -o "$DEPLOY_USER" -g "$DEPLOY_USER" -m 700 "$DEPLOY_HOME/.ssh"
  if [[ -s /root/.ssh/authorized_keys && ! -s $DEPLOY_HOME/.ssh/authorized_keys ]]; then
    install -o "$DEPLOY_USER" -g "$DEPLOY_USER" -m 600 /root/.ssh/authorized_keys "$DEPLOY_HOME/.ssh/authorized_keys"
  fi
  # Sidekiq is deploy's own systemd service: keep it running without a login.
  loginctl enable-linger "$DEPLOY_USER"
  # nginx (www-data) serves current/public out of a 0750 home directory.
  usermod -aG "$DEPLOY_USER" www-data
  as_deploy '
    [[ -f ~/.ssh/id_ed25519 ]] || ssh-keygen -q -t ed25519 -N "" -C "moc-taxi deploy@$(hostname)" -f ~/.ssh/id_ed25519
    touch ~/.ssh/known_hosts
    grep -q "^github.com " ~/.ssh/known_hosts || curl -fsS https://api.github.com/meta |
      python3 -c "import json,sys; [print(\"github.com\", k) for k in json.load(sys.stdin)[\"ssh_keys\"]]" >>~/.ssh/known_hosts
  '
}

mysql_setup() {
  log "MySQL"
  local cnf=$DEPLOY_HOME/.my.cnf conf=/etc/mysql/mysql.conf.d/zz-$APP.cnf
  if [[ -f $cnf ]]; then
    DB_PASSWORD=$(awk -F= '$1 == "password" { print $2; exit }' "$cnf")
  else
    DB_PASSWORD=$(openssl rand -hex 24)
    printf '[client]\nuser=%s\npassword=%s\n' "$DB_USER" "$DB_PASSWORD" | write_once "$cnf" 600
  fi
  [[ -n $DB_PASSWORD ]] || { echo "No password= line in $cnf" >&2; exit 1; }
  # Only this app's databases: System Operator > New company creates
  # "<company>_production". PROCESS is what mysqldump needs for backups.
  mysql <<SQL
CREATE USER IF NOT EXISTS '$DB_USER'@'localhost' IDENTIFIED BY '$DB_PASSWORD';
GRANT ALL PRIVILEGES ON \`%\\_production\`.* TO '$DB_USER'@'localhost';
GRANT PROCESS ON *.* TO '$DB_USER'@'localhost';
CREATE DATABASE IF NOT EXISTS $DB_NAME CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
SQL
  if [[ ! -f $conf ]]; then
    printf '# config/deploy/server/provision.sh\n[mysqld]\nbind-address = 127.0.0.1\ninnodb_buffer_pool_size = %dM\n' \
      "$(awk '/MemTotal/ { print int($2 / 1024 / 4) }' /proc/meminfo)" >"$conf"
    systemctl restart mysql
  fi
  systemctl enable --now redis-server
}

shared_files() {
  log "Capistrano shared files"
  install -d -o "$DEPLOY_USER" -g "$DEPLOY_USER" -m 755 "$DEPLOY_TO" "$SHARED" "$SHARED/config" "$SHARED/bin"

  write_once "$SHARED/config/database.yml" 600 <<YAML
# Written by provision.sh. System Operator > New company appends to it.
default_prod: &default_prod
  adapter: mysql2
  encoding: utf8mb4
  host: localhost
  username: $DB_USER
  password: "$DB_PASSWORD"
  pool: 10
  timeout: 5000

production:
  <<: *default_prod
  database: $DB_NAME

# Tenant key matches User#company_type: 'taxi'. Same database on this install.
production_taxi:
  <<: *default_prod
  database: $DB_NAME
YAML

  write_once "$SHARED/config/secrets.yml" 600 <<YAML
production:
  secret_key_base: $(openssl rand -hex 64)
YAML

  write_once "$SHARED/config/storage.yml" 644 <<'YAML'
local:
  service: Disk
  root: <%= Rails.root.join("storage") %>

# DbBackupFile's service. Without it the app does not boot in production.
db_files_bucket:
  service: Disk
  root: <%= Rails.root.join("storage/db_files") %>
YAML

  write_once "$ENV_FILE" 600 <<ENV
# Read by Passenger (shared/bin/passenger-ruby), Sidekiq (its systemd unit)
# and cron (~/.profile). Plain KEY=value lines. After a change:
#   touch ~/$APP/current/tmp/restart.txt
#   systemctl --user restart ${APP}_sidekiq_production
RAILS_ENV=production
LANG=C.UTF-8
MALLOC_ARENA_MAX=2
APP_HOST=$SERVER_IP
APP_URL=http://$SERVER_IP
ACTION_CABLE_ORIGINS=http://$SERVER_IP
# Set to 1 once the site is on https, not before: over plain http nobody
# could stay signed in.
SESSION_COOKIE_SECURE=0
SMTP_USERNAME=
SMTP_PASSWORD=
ENV

  # Passenger cannot read an env file itself, so its Ruby loads it.
  cat >"$SHARED/bin/passenger-ruby" <<SH
#!/bin/sh
set -a
[ -r "$ENV_FILE" ] && . "$ENV_FILE"
set +a
exec "$DEPLOY_HOME/.rbenv/versions/$RUBY_VERSION/bin/ruby" "\$@"
SH
  chown "$DEPLOY_USER:$DEPLOY_USER" "$SHARED/bin/passenger-ruby"
  chmod 755 "$SHARED/bin/passenger-ruby"
}

ruby_setup() {
  log "rbenv and Ruby $RUBY_VERSION (compiles: several minutes)"
  as_deploy '
    set -e
    [[ -d ~/.rbenv ]] || git clone -q --depth 1 https://github.com/rbenv/rbenv.git ~/.rbenv
    [[ -d ~/.rbenv/plugins/ruby-build ]] || git clone -q --depth 1 https://github.com/rbenv/ruby-build.git ~/.rbenv/plugins/ruby-build
    export PATH="$HOME/.rbenv/bin:$PATH"
    eval "$(rbenv init - bash)"
    RUBY_CONFIGURE_OPTS=--disable-install-doc MAKE_OPTS="-j$(nproc)" rbenv install --skip-existing '"$RUBY_VERSION"'
    rbenv global '"$RUBY_VERSION"'
    gem install bundler --version '"$BUNDLER_VERSION"' --no-document --conservative
  '
  local marker="# $APP (provision.sh)"
  if ! grep -qF "$marker" "$DEPLOY_HOME/.profile"; then
    cat >>"$DEPLOY_HOME/.profile" <<PROFILE

$marker
export PATH="\$HOME/.rbenv/bin:\$PATH"
eval "\$(rbenv init - bash)"
if [ -r "$ENV_FILE" ]; then set -a; . "$ENV_FILE"; set +a; fi
PROFILE
  fi
}

nginx_site() {
  log "nginx + Passenger"
  [[ -e /etc/nginx/modules-enabled/50-mod-http-passenger.conf ]] ||
    ln -s /usr/share/nginx/modules-available/mod-http-passenger.load /etc/nginx/modules-enabled/50-mod-http-passenger.conf
  # One app thread per process (see ApplicationRecord.set_connection), ~500 MB
  # each: what is left after MySQL and 3 GB for Sidekiq, Redis and the OS.
  local pool
  pool=$(awk '/MemTotal/ { p = int(($2 / 1024 * 3 / 4 - 3072) / 500); print (p < 2 ? 2 : (p > 8 ? 8 : p)) }' /proc/meminfo)
  cat >"$NGINX_SITE" <<NGINX
# Written by config/deploy/server/provision.sh; rerun it rather than editing this.
passenger_max_pool_size $pool;
passenger_pool_idle_time 0;
server_tokens off;

# No public sign-up (Devise's POST /users makes an account anyone could use),
# and no Sidekiq dashboard, which has no login of its own.
map "\$request_method:\$uri" \$moc_blocked {
    default 0;
    "~^[A-Z]+:/users/sign_up" 1;
    "~^POST:/users(\\.[^/]*)?/*\$" 1;
    "~^[A-Z]+:/sidekiq" 1;
}

server {
    listen 80 default_server;
    listen [::]:80 default_server;
    server_name _;
    root $DEPLOY_TO/current/public;
    client_max_body_size 50m;
    if (\$moc_blocked) { return 403; }

    passenger_enabled on;
    passenger_app_env production;
    passenger_ruby $SHARED/bin/passenger-ruby;
    passenger_min_instances $pool;
    passenger_start_timeout 300;

    location ^~ /assets/ {
        gzip_static on;
        expires max;
        add_header Cache-Control public;
    }

    # Action Cable sockets stay open; keep them off the page-serving processes.
    location /cable {
        passenger_app_group_name ${APP}_cable;
        passenger_force_max_concurrent_requests_per_process 0;
    }
}
NGINX
  rm -f /etc/nginx/sites-enabled/default
  ln -sfn "$NGINX_SITE" "/etc/nginx/sites-enabled/$APP"
  nginx -t
  systemctl enable nginx
  systemctl restart nginx
}

[[ $(id -u) == 0 ]] || { echo "Run as root." >&2; exit 1; }
. /etc/os-release
[[ ${VERSION_CODENAME:-} == noble ]] || { echo "Needs Ubuntu 24.04." >&2; exit 1; }

packages
system_basics
deploy_user
mysql_setup
shared_files
ruby_setup
nginx_site
log "Done. Read-only deploy key for GitHub:"
cat "$DEPLOY_HOME/.ssh/id_ed25519.pub"
[[ -f /var/run/reboot-required ]] && echo "REBOOT REQUIRED"
echo PROVISION_OK
