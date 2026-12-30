# frozen_string_literal: true

# Every PDF a request produces is rendered by Sidekiq (PdfExportJob), never
# inside the request.
#
# wicked_pdf did two things inside the request: render the view to HTML, then
# run wkhtmltopdf on it -- seconds for a long ledger, holding a Puma thread
# the whole time. Only the second half moves. The HTML (and any header/footer
# templates) is still rendered HERE, because it reads everything the action
# set up -- @instance variables, helpers, current_user, the tenant connection
# -- none of which a job could rebuild. PdfExportJob then runs wkhtmltopdf on
# that finished HTML with the same options, so the document is identical.
#
# `render pdf:` (~130 calls across 41 controllers) answers in one of two ways:
#
#   * a browser navigation (GET, text/html in Accept) gets exports/preparing:
#     a small page that shows the job's progress and then opens the PDF in
#     that same tab (inline, as before) or downloads it (disposition:
#     'attachment'). Logged in, the export is also in the navbar's Downloads
#     tray. Logged out -- the shared order/invoice links that skip
#     authenticate_user! -- the page polls with a signed URL instead of the
#     session (ExportsController.signature).
#   * anything else -- API clients, POSTs, save_to_file / save_only -- still
#     gets the PDF bytes in the response, as before: the request queues the
#     job and waits for its file (WAIT_LIMIT), so wkhtmltopdf still runs in
#     Sidekiq.
#
# Only show_as_html (the ?debug view) skips this: it is HTML, not a PDF.
#
# `render_to_string(pdf: ...)` -- the PDF built in the request to attach to a
# report email -- gets the same split: the HTML is rendered here and a
# PendingPdf comes back, which makes the mail go out through Sidekiq with the
# PDF rendered there (see app/services/pending_pdf.rb).
#
# Included AFTER LegacyPdfRendering, so `super` still goes through its
# Rails 7.1 template-name fixes and then into wicked_pdf.
module BackgroundPdf
  extend ActiveSupport::Concern

  # Options that steer rendering in the request rather than wkhtmltopdf.
  RENDER_KEYS = %i[
    pdf template layout formats handlers assigns locals file inline
    show_as_html save_to_file save_only disposition basic_auth
  ].freeze

  # Not listed in any module's Reports tab: these are documents (invoices,
  # ledgers), fetched by token from the preparing page or the tray.
  DOCUMENTS_DIR = '_documents'

  # A repeat of the same request inside this window reuses the job: a
  # double-click, or Turbolinks re-requesting a page it could not swap in.
  DEDUPE_WINDOW = 60.seconds

  # How long a request that must answer with the bytes waits for the job.
  WAIT_LIMIT = 120.seconds

  # The party a filtered PDF is about: the record the action loaded, else the
  # id it was filtered on. First match wins.
  PDF_PARTY_IVARS = %i[@sys_user @staff @account].freeze
  PDF_PARTY_PARAMS = { 'sys_user_id_eq' => 'SysUser', 'sys_user_id' => 'SysUser', 'party_id' => 'SysUser',
                       'staff_id_eq' => 'Staff', 'staff_id' => 'Staff' }.freeze

  # The date range a PDF was filtered on, as the action left it (with its
  # defaults applied), else the ransack filter it was sent. First pair with a
  # date wins. Not top-level from/to: what those mean is up to each action
  # (the summaries ignore them unless period=custom), so a name built from
  # them can claim dates the PDF does not cover.
  PDF_RANGE_IVARS = [%i[@created_at_gteq @created_at_lteq], %i[@start_date @end_date],
                     %i[@book_date_gteq @book_date_lteq], %i[@date_gteq @date_lteq]].freeze
  PDF_RANGE_PARAMS = [%w[created_at_gteq created_at_lteq], %w[book_date_gteq book_date_lteq],
                      %w[salary_details_created_at_gteq salary_details_created_at_lteq],
                      %w[attendance_date_gteq attendance_date_lteq], %w[date_gteq date_lteq]].freeze

  # The single document a PDF prints (an invoice, a receipt), whose date
  # stands in for a range. First saved record wins.
  PDF_DOCUMENT_IVARS = %i[@model_object @order @purchase_sale_detail @sale @purchase
                          @sale_return @purchase_return @payment].freeze

  def make_and_send_pdf(pdf_name, options = {})
    return super if options[:show_as_html]

    pdf_name = background_pdf_name(pdf_name)
    options[:wkhtmltopdf] ||= nil
    options[:layout] ||= false
    options[:template] ||= File.join(controller_path, action_name)
    disposition = (options[:disposition] || 'inline').to_s

    # A WhatsApp delivery (WhatsappPdfDelivery) always gets its own job: a
    # reused one would finish without it.
    token = reusable_pdf_token unless whatsapp_pdf_delivery
    unless token
      html = nil
      with_legacy_pdf_rendering do
        html = render_to_string(wicked_render_opts(options))
        %i[header footer].each { |hf| prerender_background_hf(options, hf) }
        finalize_background_pdf_footer!(options)
      end
      token = queue_background_pdf(pdf_name.to_s, html, options.except(*RENDER_KEYS))
    end

    if whatsapp_pdf_delivery
      render_whatsapp_delivery_queued
    elsif preparing_page_request?(options)
      render_pdf_preparing(token, pdf_name.to_s, disposition)
    else
      send_background_pdf(token, pdf_name.to_s, disposition, options)
    end
  end

  # wicked_pdf's render_to_string(pdf: ...), minus wkhtmltopdf: see PendingPdf.
  def render_to_string(*args, &block)
    options = args.first
    return super unless options.is_a?(Hash) && options.key?(:pdf) && pending_pdf_allowed?(options)

    # As render_to_string_with_wicked_pdf prepares them.
    options = (WickedPdf.config || {}).merge(options.except(:pdf))
    html = nil
    with_legacy_pdf_rendering do
      html = render_to_string(wicked_render_opts(options))
      %i[header footer].each { |hf| prerender_background_hf(options, hf) }
      finalize_background_pdf_footer!(options)
    end
    PendingPdf.queue(html, options.except(*RENDER_KEYS).as_json)
  end

  private

  # A browser that can show the progress page and follow it to the file.
  def preparing_page_request?(options)
    return false if options[:save_to_file] || options[:save_only]

    request.get? && request.headers['Accept'].to_s.include?('text/html')
  end

  # For a PDF whose HTML an action builds itself (pos_settings#email_preview_pdf):
  # queue it and answer with the preparing page, as `render pdf:` now does.
  def render_html_pdf_in_background(pdf_name, html, wkhtmltopdf_options, disposition: 'inline')
    pdf_name = background_pdf_name(pdf_name)
    token = reusable_pdf_token || queue_background_pdf(pdf_name, html, wkhtmltopdf_options)
    render_pdf_preparing(token, pdf_name, disposition)
  end

  def render_pdf_preparing(token, title, disposition)
    render template: 'exports/preparing', layout: false, formats: [:html], content_type: 'text/html',
           locals: { token: token, title: title, disposition: disposition,
                     signature: ExportsController.signature(token) }
  end

  # The caller wanted bytes: wait for Sidekiq's file and answer exactly as
  # wicked_pdf's make_and_send_pdf did.
  def send_background_pdf(token, pdf_name, disposition, options)
    state = wait_for_background_pdf(token)
    unless state&.dig('state') == 'ready'
      message = state ? "The PDF could not be generated: #{state['error']}" : 'The PDF is still being generated. Try again in a moment.'
      return render(plain: message, status: state ? :internal_server_error : :service_unavailable,
                    content_type: 'text/plain', formats: [:text])
    end

    pdf = File.binread(ExportStore.find(state['company'], state['controller_dir'], state['file']))
    File.binwrite(options[:save_to_file], pdf) if options[:save_to_file]
    send_data(pdf, filename: "#{pdf_name}.pdf", type: 'application/pdf', disposition: disposition) unless options[:save_only]
  end

  def wait_for_background_pdf(token)
    deadline = Process.clock_gettime(Process::CLOCK_MONOTONIC) + WAIT_LIMIT
    loop do
      state = ExportStore.job_status(token)
      return state if state && %w[ready failed].include?(state['state'])
      return nil if Process.clock_gettime(Process::CLOCK_MONOTONIC) > deadline

      sleep 0.1
    end
  end

  # Inside a web request only: the jobs and mailers that build PDFs already run
  # in Sidekiq, and have no request.
  def pending_pdf_allowed?(options)
    !options[:show_as_html] && request.present?
  end

  # Exactly the render options wicked_pdf's make_pdf builds.
  def wicked_render_opts(options)
    render_opts = {
      template: options[:template],
      layout: options[:layout],
      formats: options[:formats],
      handlers: options[:handlers],
      assigns: options[:assigns]
    }
    render_opts[:inline] = options[:inline] if options[:inline]
    render_opts[:locals] = options[:locals] if options[:locals]
    render_opts[:file] = options[:file] if options[:file]
    render_opts
  end

  # wicked_pdf's prerender_header_and_footer writes the header/footer HTML to
  # a tempfile in THIS process and points wkhtmltopdf at it -- a file the job
  # would never see. Rendered to a string instead and handed over as
  # `content:`, which wicked_pdf's option parser writes to its own tempfile
  # wherever wkhtmltopdf actually runs.
  def prerender_background_hf(options, hf)
    hf_opts = options[hf] || options[hf.to_s]
    return unless hf_opts.is_a?(Hash)

    html_opts = hf_opts[:html] || hf_opts['html']
    return unless html_opts.is_a?(Hash) && (html_opts[:template] || html_opts['template'])

    render_opts = {
      template: html_opts[:template] || html_opts['template'],
      # `false` is a valid layout (no layout); do not fall through to the
      # body's pdf.html layout.
      layout: html_opts.fetch(:layout) { options[:layout] },
      formats: html_opts[:formats] || html_opts['formats'],
      handlers: html_opts[:handlers] || html_opts['handlers'],
      assigns: html_opts[:assigns] || html_opts['assigns']
    }
    render_opts[:locals] = html_opts[:locals] || html_opts['locals'] if html_opts[:locals] || html_opts['locals']
    merged = hf_opts.except(:html, 'html').merge(content: render_to_string(render_opts))
    options[hf] = merged
    options.delete(hf.to_s) if options.key?(hf.to_s)
  end

  # Sidekiq only understands wicked footer `content:` (plus margin opts). Ensure
  # POS branding footers are fully rendered here in PdfRenderContext, not only
  # when wicked `render pdf:` built the options hash.
  def finalize_background_pdf_footer!(wkhtml_options)
    return unless PosBrandingWickedPdf.wkhtml_footer_html_supported?

    footer = wkhtml_options[:footer]
    return unless footer.is_a?(Hash)
    return if simple_wicked_page_footer?(footer)

    content = footer[:content] || footer['content']
    return if pos_branding_footer_content?(content)

    pos_setting = pos_setting_for_background_footer(footer) || @pos_setting
    return unless pos_setting

    rendered = PosBrandingWickedPdf.footer_rendered(pos_setting)
    return unless rendered

    wkhtml_options[:footer] = rendered
  end

  def pos_branding_footer_content?(content)
    text = content.to_s
    text.bytesize > 500 && text.include?('data:image')
  end

  def simple_wicked_page_footer?(footer)
    keys = footer.keys.map(&:to_sym)
    keys.all? { |k| %i[right left center font_size spacing line].include?(k) }
  end

  def pos_setting_for_background_footer(footer)
    html = footer[:html] || footer['html']
    return unless html.is_a?(Hash)

    assigns = html[:assigns] || html['assigns']
    return unless assigns.is_a?(Hash)

    assigns[:pos_setting] || assigns['pos_setting']
  end

  # What the PDF is called: "<party> <from> to <to>" when the page was filtered
  # by a date range, so a ledger printed for Ali in October saves as
  # "Ali Khan 01-10-2026 to 31-10-2026.pdf" whatever the action named it. No
  # party: the action's own name, with the range added if it lacks one. No
  # range but one document (an invoice, a receipt): the action's name with the
  # document's date, "ESCO Invoice #2 12-10-2026". Neither: unchanged.
  def background_pdf_name(pdf_name)
    name = pdf_name.to_s.squish
    range = background_pdf_range
    return background_pdf_document_name(name) if range.nil?

    party = background_pdf_party
    return "#{party} #{range[:label]}" if party.present?
    return name if range[:raw].any? { |raw| name.include?(raw) }

    [name.presence, range[:label]].compact.join(' ')
  rescue StandardError => e
    # A name is never worth failing the PDF over.
    Rails.logger.warn("[BackgroundPdf] PDF name for #{controller_path}##{action_name}: #{e.class}: #{e.message}")
    pdf_name.to_s
  end

  def background_pdf_document_name(name)
    document = PDF_DOCUMENT_IVARS.lazy.map { |ivar| instance_variable_get(ivar) }
                                 .find { |value| value.is_a?(ActiveRecord::Base) && value.persisted? }
    date = background_pdf_date(document.try(:created_at))
    return name if date.nil? || name.include?(date)

    [name.presence, date].compact.join(' ')
  end

  def background_pdf_party
    record = PDF_PARTY_IVARS.lazy.map { |ivar| instance_variable_get(ivar) }
                            .find { |value| value.is_a?(ActiveRecord::Base) && value.respond_to?(:name) }
    record ||= PDF_PARTY_PARAMS.lazy.filter_map do |key, model|
      id = background_pdf_param(key)
      model.constantize.find_by(id: id) if id.to_s.match?(/\A\d+\z/)
    end.first
    record&.name.to_s.squish.presence
  end

  # { label: "01-10-2026 to 31-10-2026", raw: [the values as given] }, or nil.
  def background_pdf_range
    pairs = PDF_RANGE_IVARS.map { |pair| pair.map { |ivar| instance_variable_get(ivar) } } +
            PDF_RANGE_PARAMS.map { |pair| pair.map { |key| background_pdf_param(key, q_only: true) } }
    pairs.each do |raw_from, raw_to|
      from = background_pdf_date(raw_from)
      to = background_pdf_date(raw_to)
      next if from.nil? && to.nil?

      label = if from && to then from == to ? from : "#{from} to #{to}"
              elsif from then "from #{from}"
              else "to #{to}"
              end
      return { label: label, raw: [raw_from, raw_to].map(&:to_s).compact_blank }
    end
    nil
  end

  # A filter value from params[:q], else (unless q_only) the top level.
  def background_pdf_param(key, q_only: false)
    q = params[:q]
    value = if q.respond_to?(:key?) && q.key?(key) then q[key]
            elsif !q_only then params[key]
            end
    value.is_a?(String) ? value.strip.presence : nil
  end

  # Only values that look like a date: Date.parse alone reads "mon" as a
  # Monday and "item 5" as the 5th.
  def background_pdf_date(value)
    return nil if value.blank?

    date = if value.is_a?(String)
             return nil unless value.match?(%r{\A\s*\d{1,4}[-/.]\d{1,2}[-/.]\d{1,4}})

             Date.parse(value)
           elsif value.respond_to?(:to_date)
             value.to_date
           end
    date&.strftime('%d-%m-%Y')
  rescue ArgumentError, TypeError, RangeError
    nil
  end

  def queue_background_pdf(pdf_name, html, wkhtmltopdf_options)
    token = SecureRandom.urlsafe_base64(18)
    company = background_pdf_company
    display = pdf_name.presence || 'document'
    stored = "#{display.gsub(%r{[/\\:*?"<>|]+}, '-').strip.first(120)}--#{token.first(8)}.pdf"
    # The PDF's own title, which the browser's viewer shows and offers as the
    # file name on Print > Save as PDF. Without it the layouts' <title> wins
    # (empty, or "POS"), and the viewer falls back to "download.pdf".
    wkhtmltopdf_options = wkhtmltopdf_options.to_h.deep_symbolize_keys
    finalize_background_pdf_footer!(wkhtmltopdf_options)
    wkhtmltopdf_options[:title] = display if wkhtmltopdf_options[:title].blank?

    bytes = wkhtmltopdf_options.dig(:footer, :content).to_s.bytesize
    Rails.logger.info("[BackgroundPdf] #{token} footer_html_bytes=#{bytes}")

    ExportStore.write_job(token, with_whatsapp_delivery({
      'kind' => 'html',
      'tenant' => (Thread.current[:ar_connection_key] || Rails.env).to_s,
      'company' => company,
      'controller_dir' => DOCUMENTS_DIR,
      'file' => stored,
      'download_name' => "#{display}.pdf",
      'html' => html,
      'options' => wkhtmltopdf_options.as_json
    }, token))
    # The Downloads tray is per user; a shared link has none. A PDF going to
    # WhatsApp is not a download.
    if current_user && !whatsapp_pdf_delivery
      ExportStore.write_meta(token, company: company, user_id: current_user.id,
                                    attrs: { 'title' => display, 'filename' => display, 'delivery' => 'page' })
    end
    ExportStore.remember_request(pdf_request_key, token)
    PdfExportJob.perform_later(token)
    token
  end

  # The company the file is stored under. A shared link has no user; it
  # names its company with ?receivable= (ApplicationController#set_company_type).
  def background_pdf_company
    (super_admin_company_name.presence || RequestStore.store[:company_type].presence || 'public').to_s
  end

  def reusable_pdf_token
    ExportStore.recent_request(pdf_request_key, within: DEDUPE_WINDOW)
  end

  # A POST's form body is part of what it asks for, so it is part of the key.
  def pdf_request_key
    body = request.get? ? '' : request.request_parameters.to_query
    Digest::SHA256.hexdigest([background_pdf_company, current_user&.id, request.method, request.fullpath, body].join("\0"))
  end
end
