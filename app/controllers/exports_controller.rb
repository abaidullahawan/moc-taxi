# Status and download for background PDFs (PdfExportJob) and CSVs
# (CsvExportJob).
#
#   GET /exports                  -> this user's exports, for the navbar's
#                                    Downloads list (export_tray.js)
#   GET /exports/:token           -> {"state": "pending" | "ready" | "failed",
#                                     "percent": 0-100 while pending}
#   GET /exports/:token/download  -> the PDF, as an attachment (?inline=1 to
#                                    open it in the tab)
#   GET /exports/:token/preview   -> {"html": ..., "landscape": bool}: the
#                                    document a queued 'html' job will print,
#                                    shown by exports/preparing while it waits.
#                                    404 once the job has finished (the page
#                                    shows the PDF itself then) and for list
#                                    exports, which have no HTML until they run.
#
# Polled by exports/preparing and the Downloads tray. A file is handed over
# when either
#   * the user is logged in and the export belongs to their company -- the
#     token alone is not enough, or
#   * the request carries ?sig= for this token (ExportsController.signature):
#     the preparing page of a shared order/invoice link, which has no session.
#     It is minted by the request that queued the PDF and expires.
#
# No check_access: that looks up a user_permissions row by controller_name,
# and there is none for "exports" -- a missing row is a 500, not a denial. The
# export itself was already permission-checked by the module that queued it.
class ExportsController < ApplicationController
  SIGNATURE_TTL = 2.hours

  # Polling every half second would otherwise keep overwriting the "previous
  # page" the app's back links use.
  skip_after_action :set_request_referrer

  # A poll reads one small file. The rest of the chain -- the tenant switch,
  # the navbar's account balances and follow-up counts, the subscription check
  # -- cost ~90ms of queries per poll for nothing it uses.
  skip_before_action :set_paper_trail_whodunnit, :set_company_type, :set_pos_setting, :default_accees,
                     :get_request_referrer, :set_current_user, :check_subscription, only: %i[index status preview]

  skip_before_action :authenticate_user!, only: %i[status download preview]
  before_action :authorize_export!, only: %i[status download preview]

  def self.signature(token)
    Rails.application.message_verifier(:pdf_export).generate(token.to_s, purpose: :pdf_export, expires_in: SIGNATURE_TTL)
  end

  def index
    render json: { exports: export_tray_items }
  end

  def status
    state = ExportStore.job_status(params[:token])
    return render(json: { state: 'missing' }, status: :not_found) if state.nil? || !allowed?(state)

    render json: state.slice('state', 'error', 'percent', 'phase')
  end

  # The page renders this in an iframe sandboxed without scripts, so it is the
  # same HTML wkhtmltopdf gets and nothing in it can run.
  def preview
    job = begin
      ExportStore.read_job(params[:token])
    rescue Errno::ENOENT, JSON::ParserError # finished (and deleted) mid-read
      nil
    end
    return head(:not_found) unless job && job['kind'] == 'html' && allowed?(job)

    options = job['options'].to_h
    render json: { html: job['html'].to_s,
                   landscape: options['orientation'].to_s.casecmp?('landscape'),
                   margin_mm: preview_margins(options['margin']) }
  end

  def download
    state = ExportStore.job_status(params[:token])
    return head(:not_found) unless state && state['state'] == 'ready' && allowed?(state)

    path = ExportStore.find(state['company'], state['controller_dir'], state['file'])
    return head(:not_found) if path.nil?

    # ?inline=1 opens a PDF in the tab, as `render pdf:` used to
    # (exports/preparing). A CSV (CsvExportJob) is always an attachment.
    csv = File.extname(path.to_s).casecmp?('.csv')
    send_file path, type: csv ? 'text/csv' : 'application/pdf',
                    disposition: params[:inline].present? && !csv ? 'inline' : 'attachment',
                    filename: state['download_name'].presence || File.basename(path)
  end

  private

  # The page margins live in the wkhtmltopdf options, not the HTML: a hash of
  # sides, one number for all four, or nothing (wkhtmltopdf's 10mm).
  def preview_margins(margin)
    sides = %w[top right bottom left]
    return sides.index_with { margin.to_f } if margin.is_a?(Numeric)
    return sides.index_with { 10.0 } unless margin.is_a?(Hash)

    sides.index_with { |side| margin.key?(side) ? margin[side].to_f : 10.0 }
  end

  def authorize_export!
    authenticate_user! unless signed?
  end

  def signed?
    return false if params[:sig].blank?

    Rails.application.message_verifier(:pdf_export).verified(params[:sig].to_s, purpose: :pdf_export) == params[:token].to_s
  rescue ActiveSupport::MessageVerifier::InvalidSignature
    false
  end

  def allowed?(state)
    return true if signed?

    company = state['company'] || ExportStore.job_company(params[:token])
    company.present? && company == super_admin_company_name
  end
end
