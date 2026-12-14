# app/jobs/generate_pdf_job.rb
class GeneratePdfJob < ApplicationJob
  include PdfCsvGeneralMethod

  queue_as :default

  
  def perform(data, file_name, template_path, page_size, show_as_html, company_type, pos_setting)
    pdf_content = WickedPdf.new.pdf_from_string(
      ApplicationController.render(
        template: template_path,
        layout: 'pdf.html',
        locals: { data: data },
        page_size: page_size,
        orientation: 'Portrait',
        margin: {
          margin_top: pos_setting&.pdf_margin_top.to_f,
          margin_right: pos_setting&.pdf_margin_right.to_f,
          margin_bottom: pos_setting&.pdf_margin_bottom.to_f,
          margin_left: pos_setting&.pdf_margin_left.to_f
        },
        encoding: 'UTF-8',
        footer: {
          right: '[page] of [topage]'
        }
      ),
      show_as_html: show_as_html
    )

    save_pdf(pdf_content, file_name, company_type, 'cities_controller')
  end

  private

  # Into ExportStore (private, pruned after a week) rather than public/pdfs,
  # where it was downloadable without a login.
  def save_pdf(pdf_content, file_name, company_name, controller_name)
    ExportStore.write(:pdf, company_name, controller_name, file_name, pdf_content)
  end
end