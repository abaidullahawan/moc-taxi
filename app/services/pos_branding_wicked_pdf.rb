# frozen_string_literal: true

# WickedPdf footer + bottom margin for taxi PDFs that share POS branding
# (Company Bill, Daily Ride Details, Rawahel invoice, User Ledger SAR).
class PosBrandingWickedPdf
  FOOTER_TEMPLATE = 'layouts/pos_branding_wicked_footer'

  class << self
    # Ubuntu's wkhtmltopdf package is built without patched Qt: it prints
    # "footer-html is not support using unpatched qt" and skips the footer.
    # POS branding then belongs in the PDF body (see ApplicationHelper).
    def wkhtml_footer_html_supported?
      return @wkhtml_footer_html_supported unless @wkhtml_footer_html_supported.nil?

      @wkhtml_footer_html_supported = probe_wkhtml_footer_html_support
    end

    def render_footer_in_body?(pos_setting)
      footer_branding_height_mm(pos_setting).positive? && !wkhtml_footer_html_supported?
    end

    def margins(pos_setting)
      {
        margin: {
          top: pos_setting&.pdf_margin_top.to_f,
          bottom: bottom_margin_mm(pos_setting),
          left: pos_setting&.pdf_margin_left.to_f,
          right: pos_setting&.pdf_margin_right.to_f
        }
      }
    end

    # WickedPdf footer for `render pdf:` (BackgroundPdf queues the job).
    def footer_for_pdf(pos_setting)
      return { right: '[page] of [topage]' } if render_footer_in_body?(pos_setting)

      footer_rendered(pos_setting) || { right: '[page] of [topage]' }
    end

    # Pre-rendered footer for PdfExportJob (no controller in Sidekiq).
    def footer_rendered(pos_setting)
      return nil unless footer_branding_height_mm(pos_setting).positive?

      content = PdfRenderContext.within do
        ApplicationController.render(
          template: FOOTER_TEMPLATE,
          layout: false,
          formats: [:html],
          assigns: { pos_setting: pos_setting }
        )
      end
      {
        content: content,
        spacing: 2,
        font_size: 9
      }
    end

    def bottom_margin_mm(pos_setting)
      base = pos_setting&.pdf_margin_bottom.to_f
      base = 10.0 unless base.positive?
      branding_mm = footer_branding_height_mm(pos_setting)
      return base if branding_mm <= 0

      reserved = (branding_mm + 4.0).clamp(14.0, 48.0)
      [base, reserved].max
    end

    # Printable area height (mm) inside wkhtml page margins — fills a short page.
    def printable_body_min_height_mm(pos_setting, page_size: 'A4')
      page_heights = { 'A4' => 297.0, 'LETTER' => 279.4, 'LEGAL' => 355.6 }
      page_h = page_heights[page_size.to_s.upcase] || 297.0
      top = pos_setting&.pdf_margin_top.to_f
      top = 10.0 unless top.positive?
      bottom = bottom_margin_mm(pos_setting)
      (page_h - top - bottom).clamp(160.0, 285.0)
    end

    # Space reserved in the HTML body so content clears the in-body footer.
    def footer_branding_height_px(pos_setting)
      return 0 if footer_branding_height_mm(pos_setting) <= 0

      if pos_setting.footer_images.attached?
        h_px = pos_setting.logo_hieght.to_i.positive? ? pos_setting.logo_hieght.to_i : 72
        h_px + 24
      else
        52
      end
    end

    def footer_branding_height_mm(pos_setting)
      return 0 unless pos_setting&.footer.present?

      if pos_setting.footer_images.attached?
        h_px = pos_setting.logo_hieght.to_i.positive? ? pos_setting.logo_hieght.to_i : 72
        (h_px * 0.26 + 8).clamp(14.0, 42.0)
      elsif pos_setting.pdf_footer_three_column?
        12.0
      else
        0
      end
    end

    def probe_wkhtml_footer_html_support
      if ENV.key?('WKHTML_FOOTER_HTML_SUPPORTED')
        return ActiveModel::Type::Boolean.new.cast(ENV['WKHTML_FOOTER_HTML_SUPPORTED'])
      end

      exe = WickedPdf.config[:exe_path].presence
      return false if exe.blank? || !File.executable?(exe)

      body = Tempfile.new(['wkhtml_probe_body', '.html'])
      body.write('<!DOCTYPE html><html><body>x</body></html>')
      body.flush
      out = Tempfile.new(['wkhtml_probe_out', '.pdf'])
      err = nil
      Timeout.timeout(8) do
        err = IO.popen([exe, '--footer-html', body.path, body.path, out.path], err: [:child, :out], &:read)
      end
      !err.to_s.include?('unpatched qt')
    rescue Timeout::Error
      Rails.logger.warn('[PosBrandingWickedPdf] wkhtml footer probe timed out; using in-body footer')
      false
    rescue StandardError => e
      Rails.logger.warn("[PosBrandingWickedPdf] wkhtml footer probe failed: #{e.class}: #{e.message}")
      false
    ensure
      body&.close!
      out&.close!
    end
  end
end