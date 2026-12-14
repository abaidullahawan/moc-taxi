# A PDF that will be rendered in Sidekiq, standing in for its bytes until then.
#
# `render_to_string(pdf: ...)` in a controller (BackgroundPdf) used to run
# wkhtmltopdf inside the request, almost always to attach the result to a
# report email sent there and then:
#
#   @pdf_index = render_to_string(pdf: 'Ledger book', template: 'ledger_books/index.pdf.erb')
#   ReportMailer.new_report_email([[@pdf_index, 'Ledger_book']], subject, email, '').deliver
#
# Now the request renders only the HTML and gets one of these back. A mailer
# delivery whose arguments contain a PendingPdf is turned into deliver_later
# (PendingPdfDeferredDelivery, config/initializers/pending_pdf.rb), and when
# Sidekiq deserializes the mail job's arguments, Serializer swaps each
# PendingPdf for the real bytes -- so wkhtmltopdf runs, and the mail goes out,
# in the background. Callers do not change.
#
# It is an empty String to anything else, so code that treats it as bytes
# (the two unused renders in ReportsController#sale_detail) gets nothing
# rather than a crash; nothing in the app sends one other than by mail.
#
# The HTML waits in ExportStore's job directory (pruned after 7 days) rather
# than in Redis: a ledger can be megabytes of markup.
class PendingPdf < String
  attr_reader :token

  def self.queue(html, options)
    token = SecureRandom.urlsafe_base64(18)
    ExportStore.write_job(token, 'kind' => 'attachment', 'html' => html.to_s, 'options' => options)
    new(token)
  end

  # The bytes, rendered now. Runs inside the Sidekiq mail job. The job file is
  # kept, so a mail job retried after an SMTP failure can render it again.
  def self.render(token)
    job = ExportStore.read_job(token) || raise(ArgumentError, "PendingPdf #{token}: its HTML is gone (pruned?)")
    options = job['options'].to_h.deep_symbolize_keys
    WickedPdf.new(options[:wkhtmltopdf]).pdf_from_string(job['html'].to_s, options)
  end

  # True if a PendingPdf is anywhere in these (nested) mailer arguments.
  def self.within?(value)
    case value
    when PendingPdf then true
    when Array then value.any? { |v| within?(v) }
    when Hash then value.values.any? { |v| within?(v) }
    else false
    end
  end

  def initialize(token)
    super('')
    @token = token
  end

  # Carries the token through ActiveJob; Sidekiq gets the PDF on the way out.
  class Serializer < ActiveJob::Serializers::ObjectSerializer
    def serialize?(argument)
      argument.is_a?(PendingPdf)
    end

    def serialize(pending)
      super('token' => pending.token)
    end

    def deserialize(hash)
      PendingPdf.render(hash['token'])
    end
  end
end
