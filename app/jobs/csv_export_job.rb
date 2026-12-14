# Builds a list's CSV export in the background, the CSV counterpart of
# PdfExportJob. ApplicationController#download_csv_file queues it with a
# CsvExportService#job_payload; the page and the navbar's Downloads tray poll
# ExportsController#status with the token and fetch the file once it is ready,
# exactly as for a PDF.
#
# Unlike a PDF job this one reads the database -- the rows are fetched here,
# not in the request (see CsvExportService#job_payload for why) -- so it keeps
# ActiveJobTenantLock: establish_connection switches the tenant for every
# thread in the process.
#
# Its own `exports` queue, next to `pdf` in weight (config/sidekiq.yml): it
# was on `pdf`, where an export waiting for the tenant lock held one of the
# PDF slots, and three of them kept every invoice PDF waiting.
class CsvExportJob < ApplicationJob
  queue_as :exports

  # A failed export is reported to the page instead of retried, as for PDFs.
  sidekiq_options retry: false if respond_to?(:sidekiq_options)

  def perform(token)
    job = ExportStore.read_job(token)
    return if job.nil? # already done, or pruned

    ActiveRecord::Base.establish_connection(job['tenant'].to_sym)
    path, count = CsvExportService.run_job(job)

    ExportStore.finish_job(token, 'state' => 'ready', 'file' => File.basename(path), 'count' => count,
                                  'company' => job['company'], 'controller_dir' => job['controller_dir'])
  rescue StandardError => e
    Rails.logger.error("[CsvExportJob] #{token}: #{e.class}: #{e.message}\n#{Array(e.backtrace).first(8).join("\n")}")
    ExportStore.finish_job(token, 'state' => 'failed', 'error' => e.message.to_s.truncate(300),
                                  'company' => job&.dig('company'))
  end
end
