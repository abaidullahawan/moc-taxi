# frozen_string_literal: true

# The Tailwind entry points, shared by lib/tasks/tailwind.rake and the
# development auto-build initializer so the two cannot drift apart.
module TailwindEntryPoints
  # name => [input, output]
  ENTRIES = {
    'application' => %w[app/assets/tailwind/application.tailwind.css app/assets/builds/tailwind.css],
    'landing'     => %w[app/assets/tailwind/landing.tailwind.css     app/assets/builds/landing_tailwind.css],
    'auth'        => %w[app/assets/tailwind/auth.tailwind.css        app/assets/builds/auth_tailwind.css],
    'dashboard'   => %w[app/assets/tailwind/dashboard.tailwind.css   app/assets/builds/dashboard_tailwind.css]
  }.freeze

  # Bootstrap-side stylesheets the dashboard build also needs. That shell loads
  # no application.css, so anything the shared chrome renders there has to be
  # pulled in explicitly.
  DZ_SHEETS = {
    'app/assets/stylesheets/dashboard_v2.scss'  => 'app/assets/tailwind/generated/dashboard_v2.css',
    'app/assets/stylesheets/circular_menu.scss' => 'app/assets/tailwind/generated/circular_menu.css',
    'app/assets/stylesheets/sales_summary.scss' => 'app/assets/tailwind/generated/sales_summary.css'
  }.freeze

  # Every file whose edit should invalidate this bundle: the entry point itself
  # plus the local files it @imports. Scoped per entry on purpose - globbing all
  # of app/assets/tailwind/*.css marked all four stale whenever any one of them
  # was touched, so a dashboard edit rebuilt the landing and auth bundles too.
  #
  # Views are deliberately NOT included: Tailwind scans hundreds of them, so
  # stat-ing the lot at boot would cost more than it saves. `bin/dev` runs a
  # real watcher for that case; this covers editing a *.tailwind.css source.
  def self.sources_for(name)
    input = ENTRIES.fetch(name).first
    files = [input]

    # "./generated/foo.css" -> app/assets/tailwind/generated/foo.css.
    # Bare specifiers such as "tailwindcss" resolve inside the gem, not here.
    dir = Pathname(input).dirname
    File.read(Rails.root.join(input)).scan(/@import\s+"([^"]+)"/).flatten.each do |ref|
      next unless ref.start_with?('.')

      files << dir.join(ref).cleanpath.to_s
    end

    files += DZ_SHEETS.keys if name == 'dashboard'
    files.uniq.select { |f| File.exist?(Rails.root.join(f)) }
  rescue Errno::ENOENT
    [input].select { |f| File.exist?(Rails.root.join(f)) }
  end

  # Marker touched after each successful build.
  #
  # The build OUTPUT cannot be used as the timestamp: the Tailwind CLI skips
  # writing when the generated CSS is byte-identical, so a bundle whose source
  # changed only in ways that produce the same output would keep its old mtime
  # and read as stale forever, rebuilding on every single boot.
  def self.stamp_for(name)
    Rails.root.join('tmp/tailwind', "#{name}.stamp")
  end

  def self.record_build(name)
    stamp = stamp_for(name)
    FileUtils.mkdir_p(stamp.dirname)
    FileUtils.touch(stamp)
  end

  # A bundle is stale when its output is missing, it has never been built here,
  # or any of its sources changed since that build.
  def self.stale
    ENTRIES.keys.select do |name|
      next true unless File.exist?(Rails.root.join(ENTRIES.fetch(name).last))

      stamp = stamp_for(name)
      next true unless File.exist?(stamp)

      built = File.mtime(stamp)
      sources_for(name).any? { |f| File.mtime(Rails.root.join(f)) > built }
    end
  end
end
