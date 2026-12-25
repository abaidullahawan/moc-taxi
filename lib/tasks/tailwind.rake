# Tailwind builds, driven by Bundler instead of npm.
#
# This app has FOUR Tailwind entry points, not the single
# application.tailwind.css that tailwindcss-rails assumes, so its stock
# tailwindcss:build task cannot drive them. These tasks call the same binary
# (vendored by the tailwindcss-ruby gem) once per entry point.
#
#   bin/rails tailwind:build     # all four, minified
#   bin/rails tailwind:dashboard # just the dashboard/CRM one (the usual edit loop)
#   bin/rails tailwind:watch     # rebuild the dashboard on change
#
# The npm scripts in package.json remain and still work; these are the
# Node-free equivalent, so deploy targets need only Ruby.

require Rails.root.join('lib/tailwind_entry_points')

namespace :tailwind do
  # Shared with config/initializers/tailwind_autobuild.rb, so the dev auto-build
  # and the deploy build can never disagree about what builds into what.
  ENTRY_POINTS = TailwindEntryPoints::ENTRIES
  DZ_SHEETS    = TailwindEntryPoints::DZ_SHEETS

  # Strip `//` line comments — the one thing in those SCSS files that plain CSS
  # rejects. Quote-aware, so a `//` inside content: "…" survives, and `://` in a
  # URL is left alone. Ruby port of bin/build-dz-css.mjs, so the build needs no
  # Node; the .mjs stays for the npm scripts.
  def self.strip_line_comments(source)
    source.each_line.map do |line|
      quote = nil
      cut = nil
      i = 0
      while i < line.length
        ch = line[i]
        if quote
          if ch == '\\' then i += 1
          elsif ch == quote then quote = nil
          end
        elsif ch == '"' || ch == "'"
          quote = ch
        elsif ch == '/' && line[i + 1] == '*'
          break                      # block comment: CSS understands it already
        elsif ch == '/' && line[i + 1] == '/' && line[i - 1] != ':'
          cut = i
          break
        end
        i += 1
      end
      cut ? "#{line[0...cut].rstrip}\n" : line
    end.join
  end

  def self.tailwind_bin
    require 'tailwindcss-ruby'
    Tailwindcss::Ruby.executable
  rescue LoadError
    'tailwindcss'
  end

  desc 'Regenerate the dz-* CSS the dashboard build imports (from the SCSS sources)'
  task :dz do
    DZ_SHEETS.each do |src_rel, out_rel|
      src = Rails.root.join(src_rel)
      out = Rails.root.join(out_rel)
      abort "tailwind:dz — missing source #{src_rel}" unless File.exist?(src)

      banner = "/* GENERATED FILE — do not edit.\n" \
               "   Source: #{src_rel}\n" \
               "   Regenerate with: bin/rails tailwind:dz */\n\n"

      FileUtils.mkdir_p(File.dirname(out))
      File.write(out, banner + strip_line_comments(File.read(src)))
      puts "dz css: #{src_rel} -> #{out_rel}"
    end
  end

  ENTRY_POINTS.each do |name, (input, output)|
    desc "Build the #{name} Tailwind bundle"
    task name.to_sym do
      # Only the dashboard entry point imports the generated dz CSS.
      Rake::Task['tailwind:dz'].invoke if name == 'dashboard'

      cmd = [tailwind_bin, '-i', Rails.root.join(input).to_s,
                           '-o', Rails.root.join(output).to_s, '--minify']
      puts "tailwind: #{input} -> #{output}"
      abort "tailwind:#{name} failed" unless system(*cmd)

      # Lets the development auto-build tell "already built" from "never built",
      # which the output's mtime cannot: the CLI leaves the file untouched when
      # the generated CSS is unchanged.
      TailwindEntryPoints.record_build(name)
    end
  end

  # Watch every entry point, not just the dashboard: editing a landing page
  # (app/views/home/**) only rebuilds landing_tailwind.css, and a devise page
  # only rebuilds auth_tailwind.css, so a dashboard-only watcher silently misses
  # most edits. One tailwind --watch process per entry point, all in foreground.
  #
  #   bin/rails tailwind:watch              # all four
  #   bin/rails tailwind:watch[landing]     # just one (zsh: quote it)
  #
  # Not minified: --minify costs time on every rebuild and the output is only
  # ever read by a developer here. tailwind:build still minifies for deploy.
  desc 'Watch and rebuild Tailwind bundles on change (all entry points, or one via [name])'
  task :watch, [:entry] do |_t, args|
    names = if args[:entry].present?
              ENTRY_POINTS.key?(args[:entry]) ? [args[:entry]] :
                abort("unknown entry point #{args[:entry].inspect}; expected one of #{ENTRY_POINTS.keys.join(', ')}")
            else
              ENTRY_POINTS.keys
            end

    Rake::Task['tailwind:dz'].invoke if names.include?('dashboard')

    pids = names.map do |name|
      input, output = ENTRY_POINTS[name]
      puts "tailwind:watch #{name}: #{input} -> #{output}"
      # --watch=always, not --watch: plain --watch is driven by stdin and exits
      # the moment stdin closes, which is what happens to a spawned child here
      # (and under foreman/nohup). It builds once and silently stops watching.
      spawn(tailwind_bin, '-i', Rails.root.join(input).to_s,
                          '-o', Rails.root.join(output).to_s, '--watch=always')
    end

    # Without this the tailwind processes outlive an interrupted rake run and
    # keep writing to app/assets/builds from then on.
    shutdown = lambda do
      pids.each { |pid| Process.kill('TERM', pid) rescue nil }
      pids.each { |pid| Process.wait(pid) rescue nil }
    end
    %w[INT TERM].each { |sig| Signal.trap(sig) { shutdown.call; exit } }

    puts "watching #{names.size} entry point(s) - Ctrl-C to stop"
    begin
      Process.waitall
    rescue Interrupt
      shutdown.call
    end
  end

  desc 'Build every Tailwind bundle'
  task build: ENTRY_POINTS.keys.map { |n| "tailwind:#{n}" }
end

desc 'Build every Tailwind bundle'
task tailwind: 'tailwind:build'

# tailwindcss-rails ends its own build.rake with
#   Rake::Task['assets:precompile'].enhance(['tailwindcss:build'])
# and that stock task compiles the single app/assets/tailwind/application.css
# the gem assumes. This app has four entry points and no such file, so
# `rails assets:precompile` aborted with
#   Specified input file `./app/assets/tailwind/application.css` does not exist.
#
# Rails loads railtie rake tasks before the app's lib/tasks, so the gem's task
# exists by now: strip its action and make it delegate to ours. The precompile
# (and test:prepare) hooks the gem installed then drive the real build.
if Rake::Task.task_defined?('tailwindcss:build')
  Rake::Task['tailwindcss:build'].clear_actions
  Rake::Task['tailwindcss:build'].enhance(['tailwind:build'])
end
