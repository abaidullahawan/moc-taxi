# Daily activity summary sent to each tenant's owner, with every record behind
# the totals attached as a PDF. See DailyDigest.
class DigestMailer < ApplicationMailer
  helper DailyDigestHelper

  # The Gmail account SMTP logs in as (config/environments/*.rb).
  default from: 'MunshiOnClick <munchionclick@gmail.com>'

  # crm., not the bare domain: munshionclick.com is a separate server still on
  # old code, and the app these digests describe is served from crm.
  APP_URL = ENV.fetch('APP_URL', 'https://crm.munshionclick.com')

  # A PNG of the MOC mark (moc-logo.svg without its tagline). Gmail and Outlook
  # don't render SVG, and an inline attachment shows without the recipient's
  # client having to fetch anything from our server.
  LOGO_PATH = Rails.root.join('app/assets/images/moc-logo-email.png')

  # attach_pdf: false is Settings' email preview (PosSettingsController), which
  # shows the body only: the attachment is named, as the real mail names it,
  # but not rendered -- that ran wkhtmltopdf inside the request just to draw
  # the preview. DailyDigestJob always attaches it.
  def daily(digest, attach_pdf: true)
    @digest = digest
    @app_url = APP_URL
    attachments.inline['moc-logo.png'] = File.binread(LOGO_PATH)
    if digest.activity?
      name = "daily-report-#{digest.tenant}-#{digest.date.iso8601}.pdf"
      if !attach_pdf
        @pdf_name = name
      elsif (pdf = report_pdf(digest))
        @pdf_name = name
        attachments[@pdf_name] = pdf
      end
    end

    mail(**digest.recipients,
         subject: "#{digest.company_name}: daily summary (#{digest.date.strftime('%d %b %Y')})")
  end

  # Sent by UserPerformanceJob with the daily report: the previous day's CRM
  # work per user (UserPerformanceDigest). No attachment; the email links to
  # /user-performance for that day.
  def performance(digest)
    @digest = digest
    @app_url = APP_URL
    @page_url = "#{APP_URL}/user-performance?#{{ period: 'custom', from: digest.date.iso8601, to: digest.date.iso8601 }.to_query}"
    attachments.inline['moc-logo.png'] = File.binread(LOGO_PATH)

    active = digest.active_rows.size
    mail(**digest.recipients,
         subject: "#{digest.company_name}: user performance (#{digest.date.strftime('%d %b %Y')}) · " \
                  "#{active} of #{digest.rows.size} active, #{digest.totals[:closed].first} closed")
  end

  # Sent by NewLeadAlertJob within a minute or two of leads arriving. `leads`
  # is capped at NewLeadAlertJob::LIST_LIMIT; `total` is the real count.
  def new_leads(digest, leads, total)
    @digest = digest
    @leads = leads
    @total = total
    @app_url = APP_URL
    attachments.inline['moc-logo.png'] = File.binread(LOGO_PATH)

    subject = if total == 1
                lead = leads.first
                "New lead: #{lead.name}#{" (#{lead.lead_source.title})" if lead.lead_source&.title.present?}"
              else
                "#{total} new leads"
              end
    mail(**digest.recipients, subject: "#{subject} - #{digest.company_name}")
  end

  # Sent by ActivityAlertJob: everything created, edited or deleted in the
  # company since its last activity email, as an ActivityFeed, and -- when
  # given -- today's and yesterday's follow-ups (FollowUpBrief), with the full
  # list attached as a PDF. from/to are nil when only follow-ups are sent.
  # attach_pdf: false is Settings' preview, as for #daily.
  def activity(digest, feed, from, to, follow_ups: nil, attach_pdf: true)
    @digest = digest
    @sections = feed.sections
    @total = feed.changes.size
    @limit = ActivityAlertJob::LIST_LIMIT
    @brief_limit = ActivityFeed::BRIEF_LIMIT
    @follow_ups = follow_ups
    @follow_up_limit = FOLLOW_UP_LIST_LIMIT
    @from = from
    @to = to
    @sent_at = to || follow_ups&.now || Time.zone.now
    @app_url = APP_URL
    attachments.inline['moc-logo.png'] = File.binread(LOGO_PATH)

    if follow_ups
      name = "follow-ups-#{digest.tenant}-#{follow_ups.today.iso8601}.pdf"
      if !attach_pdf
        @pdf_name = name
      elsif (pdf = follow_ups_pdf(digest, follow_ups))
        @pdf_name = name
        attachments[@pdf_name] = pdf
      end
    end

    counts = @sections.map { |section, list| "#{list.size} #{section.downcase}" }
    subject = if @total == 1 then "#{@sections.first.last.first.action}: #{@sections.first.last.first.title}"
              elsif @total.positive? then counts.first(3).join(', ')
              end
    if follow_ups
      subject = [subject, "#{follow_ups.today_items.size} follow-ups today, #{follow_ups.yesterday_items.size} yesterday"].compact.join(' · ')
    end
    mail(**digest.recipients, subject: "#{subject} - #{digest.company_name}")
  end

  # Follow-ups listed in the email body per day; the PDF has all of them.
  FOLLOW_UP_LIST_LIMIT = 40

  # The report attachment's wkhtmltopdf options. No footer:/header: -- the
  # Ubuntu wkhtmltopdf package (dev and prod) is the unpatched-Qt build and
  # drops them without a word.
  REPORT_PDF_OPTIONS = {
    page_size: 'A4', orientation: 'Portrait', encoding: 'UTF-8',
    margin: { top: 12, bottom: 12, left: 10, right: 10 }
  }.freeze

  # The report attachment as HTML. Public so Settings' preview
  # (PosSettingsController#email_preview_pdf) can queue the same document
  # through Sidekiq instead of building the whole mail in the request.
  def self.report_html(digest)
    ApplicationController.render(
      template: 'digest_mailer/report', formats: [:pdf], layout: false,
      assigns: { digest: digest, logo_data_uri: "data:image/png;base64,#{Base64.strict_encode64(File.binread(LOGO_PATH))}" }
    )
  end

  # The follow-ups attachment as HTML, like report_html.
  def self.follow_ups_html(digest, follow_ups)
    ApplicationController.render(
      template: 'digest_mailer/follow_ups', formats: [:pdf], layout: false,
      assigns: { digest: digest, follow_ups: follow_ups,
                 logo_data_uri: "data:image/png;base64,#{Base64.strict_encode64(File.binread(LOGO_PATH))}" }
    )
  end

  private

  def follow_ups_pdf(digest, follow_ups)
    WickedPdf.new.pdf_from_string(self.class.follow_ups_html(digest, follow_ups), REPORT_PDF_OPTIONS.deep_dup)
  rescue StandardError => e
    Rails.logger.error("[DigestMailer] follow-ups PDF for #{digest.tenant} failed: #{e.class}: #{e.message}")
    nil
  end

  # A broken wkhtmltopdf costs the owner the attachment, not the email.
  def report_pdf(digest)
    WickedPdf.new.pdf_from_string(self.class.report_html(digest), REPORT_PDF_OPTIONS.deep_dup)
  rescue StandardError => e
    Rails.logger.error("[DigestMailer] PDF for #{digest.tenant} failed: #{e.class}: #{e.message}")
    nil
  end
end
