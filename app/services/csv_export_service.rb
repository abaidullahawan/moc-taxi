# app/services/csv_export_service.rb
require "csv"

class CsvExportService
  # records: the rows to export, when they do not come from the controller --
  # CsvExportJob passes the ones it rebuilt from job_payload, with their
  # model, which an empty Array cannot tell the fallback header.
  #
  # header: { field => label } to use instead of the csv_templates row, for an
  # export whose columns the code owns (the products list's With stock /
  # Without stock). It rides in job_payload so CsvExportJob uses it too.
  def initialize(table_name:, method_name:, query:, company_name:, controller_name:, controller: nil, records: nil,
                 model: nil, header: nil)
    @table_name = table_name
    @method_name = method_name
    @query = query
    @company_name = company_name
    @controller_name = controller_name
    @controller = controller
    @model = model
    @header_override = header.presence&.to_h&.transform_keys(&:to_s)

    # A variant with no row of its own (a "show" export on a tenant that only
    # had "index" seeded) uses the table's index columns, which suit one record
    # as well as many, rather than failing the export.
    @csv_template = CsvTemplate.find_by(table_name: @table_name, method_name: @method_name) ||
                    CsvTemplate.find_by(table_name: @table_name, method_name: 'index')

    @records = if records
                 records
               elsif @controller&.instance_variable_get(:@sorted_data).present?
                 @controller.instance_variable_get(:@sorted_data)
               else
                 @query.result
               end
    # Only the ticked rows, when the toolbar's Export CSV sent ?ids= (in the
    # request; the job's rebuilt records are already those).
    @records = ExportSelection.narrow(@records, @controller.params) if records.nil? && @controller
    # Associations the columns read, loaded in a few queries rather than one
    # per row; the job takes them from the relation (records_source). Opt-in:
    # a controller sets @csv_export_preload, as PdfExportService's.
    preload = @controller&.instance_variable_get(:@csv_export_preload)
    @records = @records.preload(preload) if records.nil? && preload.present? && @records.is_a?(ActiveRecord::Relation)
  end

  # A table with no csv_templates row (never seeded on this tenant — the
  # returns lists have none at all) exports its own columns instead of
  # failing, as PdfExportService falls back to a generic template. Worked out
  # on first use, not in initialize: the fallback reads every record to drop
  # empty columns, and job_payload must not load them in the request.
  def header_hash
    @header_hash ||= begin
      header = if @header_override then @header_override
               elsif @csv_template then parse_header(@csv_template.header)
               else drop_blank_columns(fallback_header)
               end
      raise "CSV header is missing or invalid" if header.blank?
      header
    end
  end

  # --- background export (CsvExportJob) -------------------------------------
  #
  # The request only describes the rows; the job reads them. For a list of
  # thousands of rows the reading IS the work -- each column such as
  # "customer.name" is a query per row -- so doing it here would hold the web
  # worker exactly as the old synchronous download did. (PdfExportService can
  # load its rows in the request because wkhtmltopdf, not the query, is its
  # slow part.)
  #
  #   'sql'     an ActiveRecord::Relation: its SQL, which keeps the filters,
  #             ordering and any computed select columns, run again by the job
  #   'ids'     a relation that eager_loads through a JOIN, where the SQL
  #             would return one row per child: its ids, in order
  #   'records' an Array of records (a controller's @sorted_data, already
  #             loaded): their raw attributes, rebuilt with .instantiate
  #   'values'  anything else (hashes, structs): read here, as finished rows
  def job_payload(user:, tenant:)
    # Raises ExportRowLimit::Exceeded; download_csv_file turns it into a notice.
    ExportRowLimit.check!(@records, :csv)
    {
      'kind'           => 'csv',
      'tenant'         => tenant.to_s,
      'company'        => @company_name.to_s,
      'controller_dir' => @controller_name.to_s,
      'table_name'     => @table_name.to_s,
      'method_name'    => @method_name.to_s,
      'title'          => "#{@table_name.to_s.titleize} List (CSV)",
      'user_id'        => user&.id,
      'header'         => @header_override,
      'source'         => records_source
    }
  end

  # Runs a job_payload inside the tenant's connection (see CsvExportJob).
  # Returns [saved path, row count].
  def self.run_job(job)
    source = job['source']
    if source['type'] == 'values'
      rows = source['rows']
      csv = CSV.generate(headers: true) do |out|
        out << source['header']
        rows.each { |row| out << row }
      end
      name = file_name_for(job['table_name'], rows.size)
      return [ExportStore.write(:csv, job['company'], job['controller_dir'], "#{name}.csv", csv), rows.size]
    end

    service = new(table_name: job['table_name'], method_name: job['method_name'], query: nil,
                  company_name: job['company'], controller_name: job['controller_dir'],
                  records: ExportRowLimit.load(rebuild_records(source), :csv),
                  model: source['model']&.safe_constantize, header: job['header'])
    [service.save_to_public, service.record_count]
  end

  def self.rebuild_records(source)
    case source['type']
    when 'sql'
      return [] if source['sql'].blank? # a .none relation has no SQL
      model = source['model'].constantize
      preload(model.find_by_sql(source['sql']), source['preload'])
    when 'ids'
      model = source['model'].constantize
      ids = source['ids']
      # unscoped: the ids were chosen by the request's own scopes (an archived
      # tab includes deleted rows), which must not filter them out again.
      found = ids.each_slice(1000).flat_map { |slice| model.unscoped.where(id: slice).to_a }.index_by(&:id)
      preload(ids.filter_map { |id| found[id] }, source['preload'])
    when 'records'
      source['records'].map { |class_name, attrs| class_name.constantize.instantiate(attrs) }
    else
      raise ArgumentError, "Unknown CSV export source #{source['type'].inspect}"
    end
  end

  # The relation's includes/preload, which find_by_sql drops: without them
  # every "customer.name" column is a query per row.
  def self.preload(records, associations)
    return records if records.empty? || associations.blank?

    ActiveRecord::Associations::Preloader.new(records: records, associations: symbolize(associations)).call
    records
  rescue StandardError => e
    # A preload the rows cannot take (a polymorphic name, a renamed
    # association) only costs speed; the values still load one by one.
    Rails.logger.warn("[CsvExportService] preload #{associations.inspect} skipped: #{e.class}: #{e.message}")
    records
  end

  def self.symbolize(value)
    case value
    when Hash then value.to_h { |k, v| [k.to_sym, symbolize(v)] }
    when Array then value.map { |v| symbolize(v) }
    when String then value.to_sym
    else value
    end
  end

  def self.file_name_for(table_name, count)
    "Export-#{table_name.to_s.camelize}-Total-#{count}-#{Time.zone.now.strftime('%d-%m-%Y-%H-%M')}"
  end

  def record_count
    @records.size
  end

  # Saves the CSV in ExportStore (private, kept a week for the Reports tab) and
  # returns its path, which the caller sends to the browser. The name is
  # historical: it used to write under public/csvs, where anyone could fetch it.
  def save_to_public
    save_csv(to_csv, filename, @company_name, @controller_name)
  end

  # Stream back to browser (if needed)
  def stream_to_response(controller)
    controller.send_data(
      to_csv,
      filename: "#{filename}.csv",
      type: "text/csv",
      disposition: "inline"
    )
  end

  private

  def records_source
    records = @records
    if records.is_a?(ActiveRecord::Relation)
      preload = (records.includes_values + records.preload_values + records.eager_load_values).as_json
      if records.eager_loading?
        { 'type' => 'ids', 'model' => records.klass.name, 'ids' => records.pluck(:id).uniq, 'preload' => preload }
      else
        # Bounded even though job_payload counted: the job must never read a
        # whole table, should that count have been skipped.
        { 'type' => 'sql', 'model' => records.klass.name,
          'sql' => ExportRowLimit.bounded(records, :csv).to_sql, 'preload' => preload }
      end
    elsif (rows = Array(records)).all? { |record| record.is_a?(ActiveRecord::Base) }
      { 'type' => 'records', 'model' => rows.first&.class&.name, 'records' => rows.map { |record| [record.class.name, record.attributes_before_type_cast] } }
    else
      fields = header_hash.keys.map(&:to_s)
      { 'type' => 'values', 'header' => header_hash.values,
        'rows' => rows.map { |record| fields.map { |field| value_for(record, field) } }.as_json }
    end
  end

  def save_csv(csv_content, file_name, company_name, controller_name)
    file_name = "#{file_name}.csv" unless file_name.to_s.downcase.end_with?(".csv")
    ExportStore.write(:csv, company_name, controller_name, file_name, csv_content)
  end

  FALLBACK_SKIP = %w[deleted_at guid].freeze

  # The model's columns, labelled; a belongs_to id reads as the record's name
  # or title (sys_user_id -> "Sys user", the customer's name), which is what a
  # seeded template would show.
  def fallback_header
    # CsvExportJob hands over a plain Array of records, which has no klass.
    model = @model || @records.try(:klass) || @query.try(:klass) ||
            Array(@records).find { |record| record.is_a?(ActiveRecord::Base) }&.class
    return {} unless model

    belongs = model.reflect_on_all_associations(:belongs_to).reject(&:polymorphic?)
    model.column_names.reject { |c| FALLBACK_SKIP.include?(c) }.to_h do |col|
      assoc = belongs.find { |a| a.foreign_key.to_s == col }
      label = (assoc&.name || col).to_s.humanize
      named = assoc && %w[name title].find { |attr| assoc.klass.column_names.include?(attr) rescue false }
      named ? ["#{assoc.name}.#{named}", label] : [col, label]
    end
  end

  # A table carries columns its tenant never fills (a voucher has ~45, most
  # of them for other business types), so the fallback keeps only those with
  # a value on at least one exported row.
  def drop_blank_columns(header)
    return header unless @records.respond_to?(:any?)

    kept = header.select { |field, _| @records.any? { |record| value_for(record, field.to_s).present? } }
    kept.presence || header
  end

  def parse_header(header)
    return {} if header.blank?
    parsed = header.is_a?(String) ? eval(header) : header
    raise "CSV header must be a hash" unless parsed.is_a?(Hash)
    parsed
  rescue => e
    Rails.logger.error("CSV header parsing failed: #{e.message}")
    {}
  end

  def to_csv
    headers = header_hash.values
    fields  = header_hash.keys.map(&:to_s)

    CSV.generate(headers: true) do |csv|
      csv << headers
      @records.each do |record|
        csv << fields.map { |field| value_for(record, field) }
      end
    end
  end

  def value_for(record, field)
    # Handle both ActiveRecord objects and hash data
    if record.is_a?(Hash)
      record[field.to_sym] || record[field.to_s] || nil
    else
      field.split(".").reduce(record) { |obj, method| obj.respond_to?(method) ? obj.public_send(method) : nil }
    end
  rescue => e
    Rails.logger.warn("Failed to retrieve field #{field}: #{e.message}")
    nil
  end

  def filename
    self.class.file_name_for(@table_name, @records.size)
  end
end
