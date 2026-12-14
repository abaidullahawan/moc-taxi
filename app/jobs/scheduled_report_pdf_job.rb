# One company's scheduled report PDF (chart of account, ledgers, sale, ...),
# saved under shared/reports/<period>/ for the report emails.
#
# The db:report_files_save_* / db:logs_files_save_* rake tasks (cron, see
# config/schedule.rb) used to render all ten reports for every company one
# after another inside the rake process. They now queue one of these each, so
# wkhtmltopdf runs in Sidekiq like every other PDF in the app.
#
# ApplicationRecord.chart_of_account_pdf switches the global connection and
# keeps its state in class-level variables; ActiveJobTenantLock runs one job at
# a time, so two reports cannot interleave.
class ScheduledReportPdfJob < ApplicationJob
  queue_as :default

  def perform(database, report, period, logs)
    ActiveRecord::Base.establish_connection("#{Rails.env}_#{database}".to_sym)
    ApplicationRecord.chart_of_account_pdf(database, report, period, logs)
  end
end
