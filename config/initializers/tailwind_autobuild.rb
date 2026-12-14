# frozen_string_literal: true

# Rebuild stale Tailwind bundles when the development server boots.
#
# `bin/dev` runs `rails tailwind:watch` next to the server, which is the real
# answer - it also catches new utility classes typed into a view. But a plain
# `rails server` has no watcher, so editing app/assets/tailwind/*.tailwind.css
# used to need a manual `bin/rails tailwind:build`, and forgetting it looked
# exactly like the change had not worked.
#
# This closes that gap for the common case: at boot, any bundle older than its
# CSS sources is rebuilt. Only stale entry points are built, so a normal restart
# with nothing edited costs a handful of File.mtime calls.
#
# Deliberately NOT a per-request hook: Tailwind scans hundreds of views, and
# stat-ing them on every request to decide whether to shell out would cost far
# more than it saves. Edit a view's classes and you still want `bin/dev`.
return unless Rails.env.development?
return if ENV['TAILWIND_WATCHING'] == '1'  # bin/dev already has watchers running
return if ENV['SKIP_TAILWIND_AUTOBUILD'] == '1'

Rails.application.config.after_initialize do
  # Only when actually serving - `rails runner`, `rails console`, generators and
  # rake tasks have no use for a CSS build.
  next unless defined?(Rails::Server)

  require Rails.root.join('lib/tailwind_entry_points')

  stale = TailwindEntryPoints.stale
  next if stale.empty?

  Rails.logger.info { "tailwind: rebuilding stale bundle(s): #{stale.join(', ')}" }
  warn "==> tailwind: rebuilding #{stale.join(', ')} (source newer than build)"

  # Shell out rather than loading the rake task in-process: the task spawns the
  # vendored binary and calls abort on failure, which would take the server down.
  ok = system('bundle', 'exec', 'rails', *stale.map { |n| "tailwind:#{n}" },
              out: File::NULL, err: File::NULL)
  warn(ok ? '==> tailwind: done' : '==> tailwind: build FAILED - run `bin/rails tailwind:build`')
rescue StandardError => e
  warn "==> tailwind: auto-build skipped (#{e.class}: #{e.message})"
end
