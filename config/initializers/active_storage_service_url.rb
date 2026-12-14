# frozen_string_literal: true

# `service_url` for ActiveStorage blobs — 92 views (44 of them PDF templates)
# still call it. Rails 6.1 renamed it to `url` and 7.0 removed it, so every
# one raised NoMethodError: all the PDF layouts that print the company logo
# (`@pos_setting.logo_images.first.service_url`), and the profile photos on
# the staff / customer pages. Attachments and has_one_attached proxies
# delegate to the blob, so defining it here covers all of them.
#
# What it returns depends on who is asking:
#   * Rendering a PDF (PdfRenderContext): a data: URI with the image embedded.
#     wkhtmltopdf then fetches nothing — a URL would make it call back into
#     this app (or out to S3) mid-request, which is slow, needs the host to be
#     reachable from the server, and can deadlock a single-threaded server.
#   * Anywhere else: `url`, which is exactly what service_url used to be.
#
# Either way a blob that cannot be read (an S3 blob on a machine without AWS
# credentials, a missing object) yields a transparent pixel rather than an
# exception, so one unavailable image never takes down a document or a page.
Rails.application.config.to_prepare do
  ActiveStorage::Blob.class_eval do
    blank_pixel = 'data:image/gif;base64,R0lGODlhAQABAIAAAAAAAP///yH5BAEAAAAALAAAAAABAAEAAAIBRAA7'

    define_method(:service_url) do |**options|
      if PdfRenderContext.active?
        "data:#{content_type.presence || 'application/octet-stream'};base64,#{Base64.strict_encode64(download)}"
      else
        url(**options)
      end
    rescue StandardError => e
      Rails.logger.warn("[service_url] blob #{id} (#{service_name}) unavailable: #{e.class}: #{e.message.to_s[0, 160]}")
      blank_pixel
    end
  end
end
