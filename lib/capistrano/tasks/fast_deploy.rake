# frozen_string_literal: true

# Fewer round trips to the server.
#
# Every command Capistrano sends costs about 1.2s on its own -- an ssh round
# trip, whatever the command does (log/capistrano.log: `[ -L dir ]` and
# `ln -s` each "Finished in" 1.0-1.4s). A deploy sent ~104 of them, ~89 doing
# no real work: 2-3 minutes of the 7-8. These tasks do the same work in fewer
# commands.
require 'shellwords'

# SSHKit sends `if test ! -d DIR ...` before every command inside a
# within(DIR) block: 14 extra round trips a deploy. The command itself starts
# with `cd DIR &&`, which fails just as loudly when DIR is missing, so the test
# adds nothing. Same method as SSHKit 1.25's, without it.
module SkipWithinDirectoryTest
  def within(directory, &_block)
    (@pwd ||= []).push directory.to_s
    yield
  ensure
    @pwd.pop
  end
end
SSHKit::Backend::Abstract.prepend(SkipWithinDirectoryTest)

namespace :deploy do
  # Stock Capistrano links each linked dir and file with up to three commands
  # ([ -L ], [ -d ] / [ -f ], rm, ln -s): ~40 round trips for our 11 dirs and
  # 3 files. One command each, with the same rules: an existing symlink is
  # left alone; anything else at the target is replaced by the link.
  link_script = lambda do |entries, parents|
    steps = entries.map do |target, source|
      t = target.to_s.shellescape
      "{ [ -L #{t} ] || { rm -rf #{t} && ln -s #{source.to_s.shellescape} #{t}; }; }"
    end
    ["mkdir -p #{parents.map { |p| p.to_s.shellescape }.join(' ')}", *steps].join(' && ')
  end

  namespace :symlink do
    Rake::Task['deploy:symlink:linked_dirs'].clear_actions
    task :linked_dirs do
      next unless any? :linked_dirs

      on release_roles :all do
        entries = fetch(:linked_dirs).map { |dir| [release_path.join(dir), shared_path.join(dir)] }
        execute link_script.call(entries, linked_dir_parents(release_path))
      end
    end

    Rake::Task['deploy:symlink:linked_files'].clear_actions
    task :linked_files do
      next unless any? :linked_files

      on release_roles :all do
        entries = fetch(:linked_files).map { |file| [release_path.join(file), shared_path.join(file)] }
        execute link_script.call(entries, linked_file_dirs(release_path))
      end
    end
  end

  namespace :check do
    # One `[ -f ]` per linked file before; one command for all of them now,
    # still failing the deploy on the first that is missing.
    Rake::Task['deploy:check:linked_files'].clear_actions
    task :linked_files do
      next unless any? :linked_files

      on release_roles :all do |host|
        files = linked_files(shared_path).map { |file| file.to_s.shellescape }.join(' ')
        execute "for f in #{files}; do [ -f \"$f\" ] || { echo \"Linked file $f does not exist on #{host}\" >&2; exit 1; }; done"
      end
    end
  end
end

namespace :sidekiq do
  # The unit is Type=notify, so a plain `systemctl start` waits until Sidekiq
  # has booted the app: 143-157s of every deploy, with nothing else running.
  # Start it without waiting and let it boot while the deploy finishes and the
  # web app warms up; sidekiq:wait_started then checks it came up.
  unit = -> { "#{fetch(:sidekiq_service_unit_name)}.service" }

  Rake::Task['sidekiq:start'].clear_actions
  task :start do
    on roles fetch(:sidekiq_roles) do
      execute fetch(:sidekiq_systemctl_bin), '--user', 'start', '--no-block', unit.call
    end
  end

  desc 'Wait for Sidekiq to finish booting; fail the deploy if it does not'
  task :wait_started do
    on roles fetch(:sidekiq_roles) do
      name = unit.call.shellescape
      systemctl = "#{fetch(:sidekiq_systemctl_bin)} --user"
      # "activating" while it boots, and again between Restart=on-failure
      # attempts; "active" once Sidekiq has told systemd it is ready. Up to the
      # unit's own TimeoutStartSec=300.
      execute "for i in $(seq 1 150); do s=$(#{systemctl} is-active #{name}); " \
              "[ \"$s\" = active ] && echo \"sidekiq: active after $(((i - 1) * 2))s\" && exit 0; " \
              "[ \"$s\" = failed ] && break; sleep 2; done; " \
              "#{systemctl} status --no-pager #{name} | tail -n 20; exit 1"
    end
  end
end
# Hooked after deploy:warm_up in config/deploy.rb, which defines that task and
# is loaded after this file.
