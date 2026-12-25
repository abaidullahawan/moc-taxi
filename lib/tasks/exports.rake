namespace :exports do
  desc 'Delete PDF/CSV exports (and export job files) older than ExportStore::RETENTION (7 days)'
  task prune: :environment do
    removed = ExportStore.prune!
    puts "[exports:prune] #{Time.current.iso8601} removed #{removed} file(s) older than #{ExportStore::RETENTION.inspect}"
  end
end
