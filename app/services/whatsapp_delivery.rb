# frozen_string_literal: true

# One "Send PDF on WhatsApp" click, from the click to the message going out.
#
#   awaiting_pdf  created by WhatsappSharesController#deliver: the party's number,
#                 the caption and the gateway instance are fixed here, while
#                 the request is on the tenant's database
#   rendering     the page asked the document's own PDF link for it with
#                 ?whatsapp_delivery=<id> (WhatsappPdfDelivery), which queued
#                 the PDF in PdfExportJob as usual
#   sending       PdfExportJob finished; WhatsappDocumentJob is posting it
#   sent / failed the outcome, polled by the page (WhatsappSharesController#delivery)
#
# The PDF is the same one the document's Export PDF link produces, because it
# is that link that builds it.
#
# Kept as JSON beside the export jobs, not in a table: a delivery only matters
# for the minute it takes, every tenant would need the migration, and
# ExportStore.prune! already clears storage/exports after a week.
module WhatsappDelivery
  STATES = %w[awaiting_pdf rendering sending sent failed].freeze
  # A delivery not picked up by its PDF request in this long is refused.
  CLAIM_WITHIN = 5.minutes

  module_function

  def dir
    ExportStore.jobs_dir.join('whatsapp')
  end

  def create(attrs)
    id = SecureRandom.urlsafe_base64(18)
    write(id, attrs.stringify_keys.merge('id' => id, 'state' => 'awaiting_pdf', 'created_at' => Time.current.iso8601))
    id
  end

  def find(id)
    path = path_for(id)
    File.file?(path) ? JSON.parse(File.read(path)) : nil
  rescue ArgumentError, JSON::ParserError
    nil
  end

  def update(id, attrs)
    record = find(id) or return nil
    write(id, record.merge(attrs.stringify_keys).merge('updated_at' => Time.current.iso8601))
  end

  def fail!(id, message)
    update(id, 'state' => 'failed', 'error' => message.to_s.truncate(300))
  end

  # The delivery a PDF request may fill in: this user's, this company's, and
  # not already claimed by an earlier request.
  def claimable(id, user_id:, company:)
    record = id.present? && find(id)
    return nil unless record && record['state'] == 'awaiting_pdf'
    return nil unless record['user_id'] == user_id && record['company'] == company.to_s
    return nil if Time.zone.parse(record['created_at'].to_s) < CLAIM_WITHIN.ago

    record
  end

  def write(id, data)
    FileUtils.mkdir_p(dir)
    ExportStore.atomic_write(path_for(id), data)
    data
  end

  def path_for(id)
    dir.join("#{ExportStore.safe_token(id)}.json")
  end
end
