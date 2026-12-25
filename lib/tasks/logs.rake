require 'zlib'

# Empties log/<env>.log, keeping the previous contents as <env>.log.1.gz (one
# copy, replaced each run). Scheduled every two days in config/schedule.rb.
#
# Passenger and Sidekiq keep the log open in append mode, so emptying it in
# place is safe: their next line goes to the start of the emptied file, and no
# restart is needed. On 2026-11-02 a request stuck in a loop grew
# production.log to 19 GB in a day.
namespace :logs do
  desc 'Empty log/<env>.log, keeping the previous one as <env>.log.1.gz'
  task :rotate do
    log = Rails.root.join('log', "#{Rails.env}.log").to_s
    next puts("#{log} not found") unless File.exist?(log)

    size = File.size(log)
    archive = "#{log}.1.gz"
    tmp = "#{archive}.tmp"
    begin
      Zlib::GzipWriter.open(tmp, Zlib::BEST_SPEED) do |gz|
        File.open(log, 'rb') { |f| IO.copy_stream(f, gz) }
      end
      File.rename(tmp, archive)
    rescue SystemCallError, Zlib::Error => e
      # Most likely the disk is full, which is when this task matters most:
      # empty the log anyway rather than leave the server out of space.
      File.delete(tmp) if File.exist?(tmp)
      warn "#{Time.now} could not keep a copy of #{log}: #{e.message}"
    end

    File.truncate(log, 0)
    puts "#{Time.now} emptied #{log} (#{size} bytes)"
  end
end
