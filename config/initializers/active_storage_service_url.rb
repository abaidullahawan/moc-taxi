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
    # Full-resolution logos embedded as data: URIs can push HTML into tens of MB;
    # wkhtmltopdf then dies mid-print (exit 1) on multi-page bills.
    PDF_EMBED_MAX_SIDE = 1_200
    PDF_EMBED_SKIP_RESIZE_BELOW = 120_000

    define_method(:service_url) do |**options|
      if PdfRenderContext.active?
        bytes, mime = pdf_embed_for_wkhtmltopdf
        "data:#{mime};base64,#{Base64.strict_encode64(bytes)}"
      else
        url(**options)
      end
    rescue StandardError => e
      Rails.logger.warn("[service_url] blob #{id} (#{service_name}) unavailable: #{e.class}: #{e.message.to_s[0, 160]}")
      blank_pixel
    end

    # Production DBs copied locally still point at S3 blobs; read the same key from
    # disk when the file was mirrored under storage/.
    define_method(:pdf_blob_bytes) do
      download
    rescue KeyError, ActiveStorage::FileNotFoundError => e
      raise e unless (Rails.env.development? || Rails.env.test?) && service_name.to_s != 'local'

      local = ActiveStorage::Blob.services.fetch(:local, nil)
      raise e unless local

      path = local.path_for(key)
      return File.binread(path) if File.file?(path)

      raise e
    end

    define_method(:pdf_embed_for_wkhtmltopdf) do
      data = pdf_blob_bytes
      ct = content_type.to_s.downcase
      mime = content_type.presence || 'application/octet-stream'
      return [data, mime] unless ct.start_with?('image/') && !ct.include?('svg')
      return [data, mime] if data.bytesize < PDF_EMBED_SKIP_RESIZE_BELOW
      return [data, mime] if ct == 'image/gif'

      image = MiniMagick::Image.read(data)
      image.auto_orient
      image.resize "#{PDF_EMBED_MAX_SIDE}x#{PDF_EMBED_MAX_SIDE}>"
      unless ct == 'image/jpeg'
        image.format 'jpg'
        image.quality '82'
      end
      [image.to_blob, 'image/jpeg']
    rescue StandardError => e
      Rails.logger.warn("[service_url] PDF embed resize blob #{id}: #{e.class}: #{e.message.to_s[0, 120]}")
      bytes = pdf_blob_bytes rescue nil
      raise e unless bytes.is_a?(String) && bytes.bytesize.positive?

      [bytes, content_type.presence || 'application/octet-stream']
    end
    private :pdf_embed_for_wkhtmltopdf, :pdf_blob_bytes
  end
end
