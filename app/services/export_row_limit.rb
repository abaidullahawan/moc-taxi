# app/services/export_row_limit.rb
#
# Caps how many rows one PDF or CSV export may load.
#
# An export of a list with no filters used to load the whole table: on
# 2026-10-07 the ews tenant's Product Stock PDF pulled all 1,347,848
# product_stocks rows into a Passenger worker, the user clicked again when it
# hung, and the two workers exhausted the box's 8GB. The kernel's OOM kill then
# took nginx down for 15 hours. A PDF loads its rows in the request (load); a
# CSV is counted in the request (check!) and read by CsvExportJob, which gets
# a bounded query (bounded) so Sidekiq cannot hit the same wall.
#
# The largest real exports are ~22,000 rows (a sales invoice PDF), so the caps
# sit above that.
#
#   pdf      rows a PDF may load IN THE REQUEST. A list export over this is not
#            refused: PdfExportService hands its query to PdfExportJob, which
#            reads the rows in Sidekiq instead (see PdfExportService#deferred?).
#   pdf_job  rows PdfExportJob itself may read: the backstop that keeps a
#            million-row table (the incident above) from exhausting Sidekiq.
module ExportRowLimit
  MAX_ROWS = { pdf: 30_000, pdf_job: 150_000, csv: 50_000 }.freeze

  class Exceeded < StandardError
    def initialize(kind)
      max = MAX_ROWS.fetch(kind)
      super("This list has more than #{ActiveSupport::NumberHelper.number_to_delimited(max)} rows, " \
            "the most one #{kind.to_s.split('_').first.upcase} export can hold. Narrow it with the filters " \
            '(a date range, a product, a party) and export again.')
    end
  end

  module_function

  # The records as loaded rows, never more than the cap. A relation is loaded
  # with LIMIT cap + 1, so an oversized list costs one bounded query instead of
  # the whole table. Raises Exceeded when the list is over the cap.
  def load(records, kind)
    records = bounded(records, kind).to_a if records.is_a?(ActiveRecord::Relation) && !records.loaded?
    raise Exceeded, kind if records.respond_to?(:size) && records.size > MAX_ROWS.fetch(kind)

    records
  end

  # Raises Exceeded when the list is over the cap, without loading it: a
  # relation is counted over at most cap + 1 rows.
  def check!(records, kind)
    size =
      if records.is_a?(ActiveRecord::Relation) && !records.loaded?
        counted = bounded(records, kind).count(:all)
        counted.is_a?(Hash) ? counted.size : counted # a grouped relation counts per group
      elsif records.respond_to?(:size)
        records.size
      end
    raise Exceeded, kind if size.to_i > MAX_ROWS.fetch(kind)
  rescue ActiveRecord::StatementInvalid => e
    # A select the COUNT subquery cannot wrap (a HAVING or ORDER BY on a select
    # alias). The export still goes through load or bounded, which cap it.
    Rails.logger.warn("[ExportRowLimit] #{kind} count skipped: #{e.message.truncate(200)}")
  end

  # The relation with LIMIT cap + 1. One that already has a smaller LIMIT keeps
  # it; #limit would replace it.
  def bounded(relation, kind)
    max = MAX_ROWS.fetch(kind)
    relation.limit_value && relation.limit_value <= max ? relation : relation.limit(max + 1)
  end
end
