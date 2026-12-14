# PDF email attachments are rendered in Sidekiq, not the request. See
# app/services/pending_pdf.rb.

Rails.application.config.to_prepare do
  ActiveJob::Serializers.add_serializers(PendingPdf::Serializer)
end

# A delivery whose arguments hold a PendingPdf goes through deliver_later, so
# the PDF is rendered (PendingPdf::Serializer) and the mail sent in Sidekiq.
#
# `.deliver` is not a MessageDelivery method -- it reaches Mail::Message
# through the delegator -- so it is caught too: the app's report mails all use
# it.
#
# Defined here rather than in app/ because it is prepended once, at boot: a
# reloadable module would go stale. ::PendingPdf is looked up per call, so it
# always means the current class.
module PendingPdfDeferredDelivery
  def deliver_now
    ::PendingPdf.within?(@args) ? deliver_later : super
  end

  def deliver_now!
    ::PendingPdf.within?(@args) ? deliver_later! : super
  end

  def deliver
    ::PendingPdf.within?(@args) ? deliver_later : __getobj__.deliver
  end
end

ActiveSupport.on_load(:action_mailer) do
  ActionMailer::MessageDelivery.prepend(PendingPdfDeferredDelivery)
end
