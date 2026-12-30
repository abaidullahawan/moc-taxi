# Runs wkhtmltopdf for the app, in the background. Every PDF a user asks for
# from the browser comes through here; the web request only queues it.
#
# Two kinds of job, both written with ExportStore.write_job:
#
#   * a list export too long to read in the request (PdfExportService
#     #deferred?: over 30,000 rows): the request hands over the list's query,
#     and this reads the rows, renders the template and then the PDF. Other
#     list exports are rendered in the request and come as 'html'.
#   * 'html' (BackgroundPdf, every `render pdf:`): the request already
#     rendered the view, header and footer, because they depend on the
#     action's state; this only runs wkhtmltopdf with the same options.
#
# Either way the page (exports/preparing, or the navbar's Downloads tray)
# polls ExportsController#status with the token and fetches the file when
# this marks it ready.
#
# Speed: a user is watching a progress bar, so
#   * it has its own `pdf` queue (highest weight in config/sidekiq.yml, up
#     to PDF_JOB_CONCURRENCY at once), ahead of the salary/ledger jobs on
#     `default` and clear of `critical`'s one-at-a-time limit
#   * an 'html' job touches no database, so it opts out of
#     ActiveJobTenantLock and runs alongside whatever else is running. Only a
#     list export queued before deploy (records, rendered here) still takes
#     the lock, because it switches the tenant connection.
class PdfExportJob < ApplicationJob
  queue_as :pdf
  self.tenant_lock = false

  # A failed render is reported to the page instead of retried: a retry cannot
  # fix a template error, and 25 attempts would each run wkhtmltopdf.
  sidekiq_options retry: false if respond_to?(:sidekiq_options)

  def perform(token)
    job = ExportStore.read_job(token)
    return if job.nil? # already done, or pruned

    progress = PdfExportProgress.new(token)
    path, extra =
      if job['kind'] == 'html'
        render_html_job(job, progress)
      else
        ActiveJobTenantLock::LOCK.synchronize do
          ActiveRecord::Base.establish_connection(job['tenant'].to_sym)
          progress.phase!('rendering', 3)
          [PdfExportService.render_job(job, progress: progress), { 'download_name' => "#{job['filename']}.pdf" }]
        end
      end

    ExportStore.finish_job(token, { 'state' => 'ready', 'file' => File.basename(path),
                                    'company' => job['company'], 'controller_dir' => job['controller_dir'] }.merge(extra))
    # "Send PDF on WhatsApp" asked for this PDF (WhatsappPdfDelivery).
    WhatsappDocumentJob.perform_later(job['whatsapp_delivery'], path.to_s) if job['whatsapp_delivery']
  rescue StandardError => e
    Rails.logger.error("[PdfExportJob] #{token}: #{e.class}: #{e.message}\n#{Array(e.backtrace).first(8).join("\n")}")
    ExportStore.finish_job(token, 'state' => 'failed', 'error' => e.message.to_s.truncate(300),
                                  'company' => job&.dig('company'))
    WhatsappDelivery.fail!(job['whatsapp_delivery'], 'The PDF could not be generated.') if job&.dig('whatsapp_delivery')
  end

  private

  # The HTML is final; no database is touched. Options come back from JSON
  # with string keys, and wicked_pdf reads symbols.
  def render_html_job(job, progress)
    options = job['options'].to_h.deep_symbolize_keys
    repair_pos_branding_footer!(job, options)
    # 310 of the 335 PDF templates carry no script; for those wkhtmltopdf can
    # skip its JavaScript pass and the 200ms it waits for scripts by default.
    options[:disable_javascript] = true unless scripted?(job['html'], options)
    progress.phase!('loading', PdfExportProgress::LOADING.first)
    pdf = PdfExportService::ProgressPdf.new(options[:wkhtmltopdf])
                                       .pdf_from_string(job['html'].to_s, options.merge(progress: progress))
    progress.phase!('saving', 97)
    path = ExportStore.write(:pdf, job['company'], job['controller_dir'], job['file'], pdf)
    [path, { 'download_name' => job['download_name'] }]
  end

  def scripted?(html, options)
    [html, options.dig(:header, :content), options.dig(:footer, :content)].any? { |part| part.to_s.match?(/<script/i) }
  end

  # BackgroundPdf queues HTML in the request; the footer must arrive as wicked
  # `content:` with embedded images. When that payload is missing or empty,
  # render it here on the correct tenant (same path as PdfExportService jobs).
  def repair_pos_branding_footer!(job, options)
    return unless PosBrandingWickedPdf.wkhtml_footer_html_supported?

    content = options.dig(:footer, :content).to_s
    return if content.bytesize > 500 && content.include?('data:image')

    tenant = job['tenant'].presence
    return if tenant.blank?

    ActiveJobTenantLock::LOCK.synchronize do
      ActiveRecord::Base.establish_connection(tenant.to_sym)
      ps = PosSetting.first
      return unless ps&.footer.present?
      return unless PosBrandingWickedPdf.footer_branding_height_mm(ps).positive?

      rendered = PosBrandingWickedPdf.footer_rendered(ps)
      return unless rendered

      options[:footer] = rendered
      options.merge!(PosBrandingWickedPdf.margins(ps))
      Rails.logger.info("[PdfExportJob] #{job['company']} footer repaired bytes=#{rendered[:content].to_s.bytesize}")
    end
  end
end
