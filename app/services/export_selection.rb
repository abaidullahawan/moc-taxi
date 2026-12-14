# frozen_string_literal: true

# The rows ticked on a list. The toolbar's Export PDF / Export CSV
# (v2/zerobase/shared/_crm_export_selected) send the list's own ?pdf=index /
# ?csv=index export with ?ids=1,2,3, comma-joined so a 500-row page does not
# make a URL longer than a web server accepts. PdfExportService and
# CsvExportService narrow whatever the controller handed them (its @q result
# or @sorted_data) to those ids, so every list that uses them gets it.
module ExportSelection
  module_function

  # Digits only, rather than to_i and positive?: every tenant's "Customer"
  # user group is id 0, and ticking it dropped it from the export.
  def ids(params)
    return [] if params.blank?

    params[:ids].to_s.split(',').map(&:strip).grep(/\A\d+\z/).map(&:to_i).uniq
  end

  def narrow(records, params)
    selected = ids(params)
    return records if selected.empty?

    if records.is_a?(ActiveRecord::Relation)
      records.where(records.klass.primary_key => selected)
    else
      Array(records).select { |record| selected.include?(record_id(record)) }
    end
  end

  # @sorted_data is records on some lists and Hashes on others (expenses).
  def record_id(record)
    id = record.is_a?(Hash) ? (record[:id] || record['id']) : record.try(:id)
    id.to_i if id
  end
end
