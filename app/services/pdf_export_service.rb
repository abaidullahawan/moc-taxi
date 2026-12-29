# app/services/pdf_export_service.rb
#
# A module's PDF export, in two halves:
#
#   * #job_payload runs in the request. It picks the records exactly as the
#     screen does (sorted data, barcode queries, as_json options), and returns
#     them with the template and settings as plain JSON.
#   * .render_job runs in PdfExportJob (Sidekiq). It renders that payload,
#     runs wkhtmltopdf -- the slow part, several seconds for a long list -- and
#     saves the file in ExportStore.
#
# The records are resolved in the request rather than re-queried in the job:
# many controllers build @q from tab and scope logic, or hand over a
# @sorted_data list, that a job could not reconstruct from params.
class PdfExportService
  # The user attributes the templates and layouts read (current_user.name /
  # .email / .address, and superAdmin, which walks created_by_id). Credentials
  # and tokens are left out: this goes to a file on disk.
  USER_ATTRIBUTES = %w[
    id email name user_name father_name city phone fax address
    created_by_id company_type roles_mask manager_id
  ].freeze

  # template: ERB source a controller supplies in place of the pdf_templates
  # row's content, for an export whose columns the code owns (the products
  # list's With stock / Without stock). The row's page settings still apply.
  def initialize(controller:, table_name:, method_name:, query:, company_type:, controller_name:, template: nil)
    @controller = controller
    @table_name = table_name
    @method_name = method_name
    @query = query
    @company_type = company_type
    @controller_name = controller_name
    @template_override = template

    # No row for this table (a new module such as Notes, or a tenant whose
    # pdf_templates were never seeded) used to raise "PDF template not found"
    # and 500 the export. Fall back to a generic table of the records instead.
    # @pdf_export_template_record: when a module has several index templates,
    # the controller picks the row (content and extra_settings) explicitly.
    @pdf_template = @controller.instance_variable_get(:@pdf_export_template_record)
    @pdf_template ||= PdfTemplate.find_by(table_name: @table_name, method_name: @method_name) ||
                      fallback_template

    if @method_name.to_s.include?("barcode")
      @records = @query[:result]
    elsif @controller.instance_variable_get(:@sorted_data).present?
      @records = @controller.instance_variable_get(:@sorted_data)
    else
      @records = @query.result
    end
    # Only the ticked rows, when the list's Export PDF or Download report sent
    # ?ids= (ExportSelection), as CsvExportService does. It printed the whole
    # filtered list instead.
    @records = ExportSelection.narrow(@records, @controller.params) unless @method_name.to_s.include?("barcode")
    # Associations the as_json includes read, loaded in a few queries rather
    # than one per row. Opt-in: a controller sets @pdf_export_preload.
    preload = @controller.instance_variable_get(:@pdf_export_preload)
    @records = @records.preload(preload) if preload.present? && @records.is_a?(ActiveRecord::Relation)

    # A list too long to read in the request (over ExportRowLimit's :pdf) is
    # not loaded here at all: job_payload hands its query to PdfExportJob,
    # which reads and renders it in Sidekiq. Refusing it instead was the
    # "more than 30,000 rows" notice on the 38,973-row payments list.
    if @records.is_a?(ActiveRecord::Relation) && !@records.loaded?
      @row_count = count_rows(@records)
      # Raises ExportRowLimit::Exceeded; download_pdf_file turns it into a notice.
      raise ExportRowLimit::Exceeded, :pdf_job if @row_count.to_i > ExportRowLimit::MAX_ROWS[:pdf_job]
      @deferred = @row_count.to_i > ExportRowLimit::MAX_ROWS[:pdf]
    end
    # Raises ExportRowLimit::Exceeded; download_pdf_file turns it into a notice.
    @records = ExportRowLimit.load(@records, :pdf) unless deferred?
  end

  # True when PdfExportJob, not this request, reads the rows (see initialize).
  def deferred?
    @deferred == true
  end

  # Everything PdfExportJob needs, as JSON-safe data. `tenant` is the database
  # key the job connects to (the request's company_type).
  #
  # A deferred list (see #deferred?) carries 'source' — the query, as
  # CsvExportService describes one — and 'as_json' instead of 'data'; it is
  # queued as is rather than through html_job, and render_job reads the rows.
  def job_payload(user:, tenant:)
    json_opts = @controller.instance_variable_get(:@pdf_export_as_json_options)

    payload = {
      'tenant'         => tenant.to_s,
      'company'        => @company_type.to_s,
      'controller_dir' => @controller_name.to_s,
      'table_name'     => @table_name.to_s,
      'template'       => (@template_override || @pdf_template.content).to_s,
      'settings'       => settings,
      'filename'       => filename,
      # Only the fallback template reads this; seeded templates ignore it.
      'title'          => "#{@table_name.to_s.titleize} List",
      'user'           => user&.attributes&.slice(*USER_ATTRIBUTES),
      'sys_type'       => @controller.instance_variable_get(:@pos_setting_sys_type_downcase),
      # Figures about the whole list rather than one row (the ledger's totals
      # and product summary), as JSON-safe data. Opt-in: a controller sets
      # @pdf_export_extras; templates read it as the `extras` local.
      'extras'         => @controller.instance_variable_get(:@pdf_export_extras).as_json
    }
    return payload.merge('kind' => 'records', 'source' => records_source, 'as_json' => json_opts.as_json, 'count' => @row_count) if deferred?

    data = json_opts.present? ? @records.as_json(json_opts) : @records.as_json
    payload.merge('data' => data, 'count' => Array(data).size)
  end

  # Renders a job_payload into a PDF and saves it. Runs inside the tenant's
  # connection (see PdfExportJob). Returns the saved path. For a deferred list
  # (a 'source' instead of 'data': too long to read in the request), and for
  # jobs queued before html_job existed; other list exports go as html_job.
  #
  # progress: a PdfExportProgress, which the navbar's Downloads list reads.
  def self.render_job(job, progress: nil)
    job = job.merge('data' => load_source(job)) if job['source']
    html, pdf_options = build_document(job)

    progress&.phase!('loading', PdfExportProgress::LOADING.first)
    pdf =
      if progress
        ProgressPdf.new.pdf_from_string(html, pdf_options.merge(progress: progress))
      else
        WickedPdf.new.pdf_from_string(html, pdf_options)
      end
    progress&.phase!('saving', 97)
    # Suffixed as html_job's files are, so two exports sharing a name do not
    # overwrite each other; PdfExportJob sends it as "<filename>.pdf".
    ExportStore.write(:pdf, job['company'], job['controller_dir'], "#{job['filename']}--#{SecureRandom.hex(4)}.pdf", pdf)
  end

  # A deferred list's rows, read from the query job_payload stored and turned
  # into the same JSON the request would have sent. Bounded at :pdf_job.
  def self.load_source(job)
    records = ExportRowLimit.load(CsvExportService.rebuild_records(job['source']), :pdf_job)
    opts = job['as_json']
    opts.present? ? records.as_json(opts.deep_symbolize_keys) : records.as_json
  end

  # A job_payload as the 'html' job PdfExportJob runs without a database:
  # the document is rendered now, in the request (it reads PosSetting and the
  # header element), and the job only runs wkhtmltopdf. That is what lets PDF
  # jobs skip ActiveJobTenantLock instead of queueing behind every other job.
  # Rendering is cheap next to wkhtmltopdf: ~0.3s for 3,000 rows.
  def self.html_job(job)
    html, pdf_options = build_document(job)
    # The name is for people ("WS TRADERS 13-10-2026"), so two exports can share
    # it; the stored file gets a suffix so the second does not overwrite the first.
    {
      'kind' => 'html', 'tenant' => job['tenant'], 'company' => job['company'],
      'controller_dir' => job['controller_dir'], 'file' => "#{job['filename']}--#{SecureRandom.hex(4)}.pdf",
      'download_name' => "#{job['filename']}.pdf", 'html' => html,
      'options' => pdf_options.merge(title: job['filename']).as_json
    }
  end

  # [html, wkhtmltopdf options] for a job_payload. Needs the tenant's database.
  def self.build_document(job)
    settings = job['settings'].to_h.symbolize_keys
    user = job['user'].present? ? User.new(job['user']).tap(&:readonly!) : nil
    pos_setting = PosSetting.first
    # The request's before_actions set these; seeded templates and the PDF
    # layouts read them.
    assigns = { pos_setting: pos_setting, pos_setting_sys_type_downcase: job['sys_type'] }

    html = render(inline: job['template'], layout: 'pdf_layout', assigns: assigns,
                  locals: { data: job['data'], extras: job['extras'] || {}, current_user: user,
                            filename: job['filename'], title: job['title'] })

    pdf_options = { encoding: 'UTF-8', orientation: settings[:orientation], page_size: settings[:page_size] }

    if settings[:footer_variant].to_s == 'user_ledger_sar'
      pdf_options[:margin] = {
        top: pos_setting&.pdf_margin_top.to_f,
        bottom: pos_setting&.pdf_margin_bottom.to_f,
        left: pos_setting&.pdf_margin_left.to_f,
        right: pos_setting&.pdf_margin_right.to_f
      }
    end

    if settings[:header]
      pdf_header = PdfTemplateElement.find_by(pdf_template_id: nil, title: "pdf_header")

      if pdf_header.present?
        logo_url = "https://munshionclick.com/images/logo.png"
        # service_url inside PdfRenderContext embeds the logo as a data: URI, so
        # wkhtmltopdf fetches nothing — and an unreadable blob (e.g. an S3 logo
        # without credentials) degrades to a blank pixel instead of raising and
        # aborting the whole export, as blob.url did.
        if pos_setting.present? && pos_setting.persisted? && pos_setting.logo_images.present?
          logo_url = PdfRenderContext.within { pos_setting.logo_images.first.service_url }
        end

        pdf_options[:header] = {
          content: render(inline: pdf_header.content.to_s.gsub('[[image]]', logo_url),
                          layout: 'layouts/pdf_header', assigns: assigns)
        }
      end
    end

    if settings[:footer]
      pdf_options[:footer] =
        if settings[:footer_variant].to_s == 'user_ledger_sar'
          printed = Time.zone.now.strftime('%d %b %Y')
          {
            font_size: 9,
            spacing: 4,
            left: user_ledger_sar_footer_contact_line(pos_setting),
            right: "#{printed} | Page [page] of [topage]"
          }
        else
          {
            content: render(inline: '', layout: 'layouts/pdf_footer', assigns: assigns),
            left: "Total Records #{job['count']}",
            right: 'Page [page] of [topage]',
            font_size: 8
          }
        end
    end

    [html, pdf_options]
  end

  # WickedPdf with its progress: callback made safe for our options.
  #
  # The gem's own invoke_with_progress runs `PTY.spawn(command.join(' '))` --
  # one string, through a shell. The footer options carry spaces and brackets
  # ("Total Records 12", "Page [page] of [topage]"), which the shell would
  # split into stray arguments and glob, so every export with a footer would
  # fail the moment progress was turned on. The arguments are passed as an
  # array here instead: no shell, no splitting.
  class ProgressPdf < WickedPdf
    def invoke_with_progress(command, options)
      output = []
      PTY.spawn(*command) do |stdout, _stdin, pid|
        begin
          stdout.each_line("\r") do |line|
            output << line.chomp
            options[:progress].call(line)
          end
        rescue Errno::EIO
          # The child closed the terminal on exit -- expected.
        ensure
          ::Process.wait(pid)
        end
      end
      return if $?&.success?

      combined = output.join("\n")
      snippet = combined.length > 2_000 ? "#{combined.first(1_000)}\n…\n#{combined.last(1_000)}" : combined
      raise "#{command.first} failed (exit #{$?&.exitstatus.inspect}). Output was: #{snippet}"
    end
  end

  # Renders outside a request. PdfRenderContext is what the request path got
  # from LegacyPdfRendering: it makes attached images embed as data: URIs,
  # since wkhtmltopdf cannot fetch them.
  def self.render(**options)
    PdfRenderContext.within { ApplicationController.render(**options) }
  end

  def self.user_ledger_sar_footer_contact_line(pos_setting)
    bits = []
    website = pos_setting&.website.to_s.strip.sub(/\Ahttps?:\/\//i, '')
    bits << website if website.present?
    pos_setting&.phone.to_s.split(/[,|]/).map(&:strip).reject(&:blank?).each { |p| bits << p }
    bits.join(' | ')
  end

  private

  # extra_settings is Ruby hash source on each pdf_templates row, e.g.
  # {"header": true, "page_size": "A4"}. Stringified for the job's JSON.
  def settings
    raw = @pdf_template.extra_settings.present? ? eval(@pdf_template.extra_settings) : {}
    raw.to_h.transform_keys(&:to_s)
  end

  # Rows in the relation, counted over at most :pdf_job + 1. nil when the
  # select cannot be wrapped in a COUNT (a HAVING or ORDER BY on a select
  # alias); such a list is read here as before, under the :pdf cap.
  def count_rows(relation)
    counted = ExportRowLimit.bounded(relation, :pdf_job).count(:all)
    counted.is_a?(Hash) ? counted.size : counted # a grouped relation counts per group
  rescue ActiveRecord::StatementInvalid => e
    Rails.logger.warn("[PdfExportService] #{@table_name} count skipped: #{e.message.truncate(200)}")
    nil
  end

  # A deferred list's query, in CsvExportService's shape so its rebuild_records
  # reads it: the SQL (filters, order and computed select columns intact), or
  # the ids when an eager_load JOIN would return a row per child.
  def records_source
    preload = (@records.includes_values + @records.preload_values + @records.eager_load_values).as_json
    if @records.eager_loading?
      { 'type' => 'ids', 'model' => @records.klass.name, 'ids' => @records.pluck(:id).uniq, 'preload' => preload }
    else
      { 'type' => 'sql', 'model' => @records.klass.name,
        'sql' => ExportRowLimit.bounded(@records, :pdf_job).to_sql, 'preload' => preload }
    end
  end

  FallbackTemplate = Struct.new(:content, :extra_settings)

  def fallback_template
    FallbackTemplate.new(
      File.read(Rails.root.join('app/views/pdf_exports/_fallback_template.html.erb')),
      # Same shape as the seeded rows: `settings` evals this, so it must be
      # valid Ruby hash source with symbol keys.
      '{"header": true, "footer": true, "page_size": "A4", "orientation": "Portrait"}'
    )
  end

  # "<customer> <from> to <to>", as the document PDFs are named (BackgroundPdf):
  #   customer  the one the list was filtered on, else the rows' customers in
  #             the order they appear (three at most, then "+N more"); no
  #             customer on any row: the list's own name
  #   range     the date filter, else the first and last row's date
  # e.g. "WS TRADERS 13-10-2026", "WS TRADERS, CASH 12-10-2026 to 13-10-2026".
  def filename
    # Long customer names are cut, never the range.
    party = (export_party || @table_name.to_s.titleize).truncate(90, omission: '…')
    [party, export_range].compact.join(' ').squish.gsub(%r{[/\\:*?"<>|]+}, '-')
  rescue StandardError => e
    # A name is never worth failing the export over.
    Rails.logger.warn("[PdfExportService] export name for #{@table_name}: #{e.class}: #{e.message}")
    "#{@table_name.to_s.titleize} #{Time.zone.today.strftime('%d-%m-%Y')}"
  end

  def export_party
    party = @controller.send(:background_pdf_party) if @controller.respond_to?(:background_pdf_party, true)
    return party if party.present?
    # A deferred list is not loaded here, and reading it for a file name would
    # undo that: it is named after the list instead.
    return nil if deferred?

    ids = Array(@records).filter_map { |record| record.try(:sys_user_id) }.uniq
    return nil if ids.empty?

    names_by_id = SysUser.where(id: ids).pluck(:id, :name).to_h
    names = ids.filter_map { |id| names_by_id[id].to_s.squish.presence }.uniq
    return nil if names.empty?

    shown = names.first(3).join(', ')
    names.size > 3 ? "#{shown} +#{names.size - 3} more" : shown
  end

  def export_range
    range = @controller.send(:background_pdf_range) if @controller.respond_to?(:background_pdf_range, true)
    return range[:label] if range

    dates = if deferred?
              # The first and last date by query rather than by loading the rows.
              return nil unless @records.klass.column_names.include?('created_at')
              column = "#{@records.klass.quoted_table_name}.created_at"
              @records.unscope(:order, :select, :limit).pick(Arel.sql("MIN(#{column})"), Arel.sql("MAX(#{column})"))
                      .to_a.compact.map(&:to_date)
            else
              Array(@records).filter_map { |record| record.try(:created_at)&.to_date }
            end
    return nil if dates.empty?

    from, to = dates.minmax.map { |date| date.strftime('%d-%m-%Y') }
    from == to ? from : "#{from} to #{to}"
  end
end
