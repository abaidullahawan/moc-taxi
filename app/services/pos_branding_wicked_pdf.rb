# frozen_string_literal: true

# WickedPdf footer + bottom margin for taxi PDFs that share POS branding
# (Company Bill, Daily Ride Details, Rawahel invoice, User Ledger SAR).
class PosBrandingWickedPdf
  FOOTER_TEMPLATE = 'layouts/pos_branding_wicked_footer'

  class << self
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

    # WickedPdf options for BackgroundPdf: footer HTML is rendered in the
    # request (see BackgroundPdf#prerender_background_hf) so the controller
    # context embeds ActiveStorage logos via PdfRenderContext.
    def footer_for_background_pdf(pos_setting)
      return nil unless footer_branding_height_mm(pos_setting).positive?

      {
        html: {
          template: FOOTER_TEMPLATE,
          layout: false,
          formats: [:html],
          assigns: { pos_setting: pos_setting }
        },
        spacing: 2,
        font_size: 9
      }
    end

    # Pre-rendered footer for PdfExportJob (no controller in Sidekiq).
    def footer_for_pdf(pos_setting)
      footer_for_background_pdf(pos_setting) || { right: '[page] of [topage]' }
    end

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
      branding_mm = footer_branding_height_mm(pos_setting)
      return base.positive? ? base : 10.0 if branding_mm <= 0

      (branding_mm + 4.0).clamp(14.0, 48.0)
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
  end
end