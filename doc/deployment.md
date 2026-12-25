# Deploying moc-taxi

moc-taxi runs on its own VPS (Ubuntu 24.04, time zone Asia/Karachi), separate
from the other moc-* apps.

| | |
|---|---|
| App | `/home/deploy/moc-taxi`, deployed with Capistrano; Passenger inside nginx |
| Jobs | Sidekiq, as the `deploy` user's service `moc-taxi_sidekiq_production` |
| Data | MySQL (`moc_taxi_production`) and Redis, on localhost only |
| Settings | `shared/moc-taxi.env` and `shared/config/*.yml`, on the server only |

## Deploying a change

```bash
bundle exec cap production deploy
```

It deploys `main` from GitHub, so push first. It needs
`config/deploy/production.rb`, which is git-ignored. On a new machine, create it:

```ruby
server 'SERVER_IP',
       user: 'deploy',
       roles: %w[app db web worker],
       ssh_options: { keys: [File.expand_path('~/.ssh/YOUR_KEY')], keys_only: true, forward_agent: false }
```

## Setting up a server

1. Add your ssh key for `root`, then run
   `ssh root@SERVER_IP 'bash -s' < config/deploy/server/provision.sh`.
   It is safe to run again. Reboot if it says so.
2. Add the key it prints to GitHub: repository Settings > Deploy keys,
   without write access.
3. Load the table structure into `moc_taxi_production` from an up-to-date
   moc-taxi database (`mysqldump --no-data`, plus the rows of
   `schema_migrations`). Neither `db/schema.rb` nor replaying `db/migrate` from
   zero works: the first is missing tables, the second stops part-way (see
   `app/services/tenant_provisioner.rb`).
4. `bundle exec cap production sidekiq:install`, then
   `bundle exec cap production deploy`.

## On the server (as `deploy`)

| Task | Command |
|---|---|
| Reload after editing `moc-taxi.env` | `touch ~/moc-taxi/current/tmp/restart.txt && systemctl --user restart moc-taxi_sidekiq_production` |
| App log | `~/moc-taxi/shared/log/production.log` |
| Jobs log | `journalctl --user -u moc-taxi_sidekiq_production -f` |
| Rails console | `cd ~/moc-taxi/current && bundle exec rails c` |

The site is plain http until it has a domain and a certificate. When it does,
change `APP_HOST`, `APP_URL` and `ACTION_CABLE_ORIGINS` in `moc-taxi.env` and
set `SESSION_COOKIE_SECURE=1`.
