# frozen_string_literal: true

# wicked_pdf's asset helper treats every src as a path under public/. Data URIs
# from PdfRenderContext's service_url (embedded logos) become broken URLs like
# file://.../public/data:image/png;base64,... and wkhtmltopdf exits during
# "Loading pages".
module WickedPdfDataUriImages
  DATA_OR_HTTP = %r{\A(?:cid|data):|\Ahttps?://}i

  def wicked_pdf_image_tag(img, options = {})
    return ''.html_safe if img.blank?

    src = img.to_s
    return image_tag(src, options) if src.match?(DATA_OR_HTTP)

    super
  end
end

ActiveSupport.on_load(:action_view) do
  prepend WickedPdfDataUriImages
end