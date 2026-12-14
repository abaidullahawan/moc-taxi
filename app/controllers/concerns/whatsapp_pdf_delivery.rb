# frozen_string_literal: true

# The middle step of "Send PDF on WhatsApp" (WhatsappDelivery).
#
# The page fetches the document's ordinary PDF link (the one Export PDF
# opens) with ?whatsapp_delivery=<id>. That action builds the PDF exactly as
# it always does, through BackgroundPdf#make_and_send_pdf or
# ApplicationController#download_pdf_file; both ask here whether the request
# is for WhatsApp, tag the PdfExportJob with the delivery, and answer with
# JSON instead of the preparing page or redirect. PdfExportJob then hands the
# file to WhatsappDocumentJob.
#
# Going through the PDF link rather than rendering the document here keeps the
# PDF identical to the downloaded one: each of those actions sets up its own
# state (GST or not, headers, the q[id_eq] search) that nothing else could
# rebuild.
module WhatsappPdfDelivery
  extend ActiveSupport::Concern

  included do
    helper_method :whatsapp_leads_on? if respond_to?(:helper_method)
  end

  private

  # Whether this company makes leads from WhatsApp chats (Settings → WhatsApp,
  # WhatsappSetting#leads_on?): the chat dock's "Create lead" bar.
  def whatsapp_leads_on?
    WhatsappSetting.for(whatsapp_delivery_company).leads_on?
  end

  # The delivery this request is building the PDF for, or nil for an ordinary
  # PDF request. Only the user who created it, in the same company, while it
  # is still waiting.
  def whatsapp_pdf_delivery
    return @whatsapp_pdf_delivery if defined?(@whatsapp_pdf_delivery)

    @whatsapp_pdf_delivery =
      if params[:whatsapp_delivery].present? && current_user
        WhatsappDelivery.claimable(params[:whatsapp_delivery].to_s, user_id: current_user.id,
                                                                   company: whatsapp_delivery_company)
      end
  end

  # The same company string WhatsappSharesController#deliver stored.
  def whatsapp_delivery_company
    Thread.current[:ar_connection_key].to_s.presence || Rails.env
  end

  # This company's WhatsApp numbers, default first (WhatsappNumber.for_company).
  def whatsapp_numbers
    @whatsapp_numbers ||= WhatsappNumber.for_company(whatsapp_delivery_company)
  end

  # The number this request sends from and reads: the current user's own
  # (WhatsappNumber.pick_for: their assigned number, else the default). With
  # choose_any, pick (a WhatsappNumber id, e.g. the dock's ?wa_number=) may
  # name any of the company's numbers instead.
  def whatsapp_number(pick = nil, choose_any: false)
    chosen = whatsapp_numbers.find { |n| n.id == pick.to_i } if choose_any && pick.present?
    chosen || WhatsappNumber.pick_for(whatsapp_numbers, current_user)
  end

  def whatsapp_not_linked_message(number)
    if whatsapp_numbers.size > 1
      "The WhatsApp number “#{number.label}” is not linked. Link it under Settings → WhatsApp first."
    else
      'WhatsApp is not linked for this company. Link a number under Settings → WhatsApp first.'
    end
  end

  # The PdfExportJob payload, tagged for WhatsappDocumentJob when this request
  # is a WhatsApp delivery. Claims the delivery here, before the job is
  # queued, so a job that finishes at once cannot have its state overwritten.
  def with_whatsapp_delivery(payload, token)
    delivery = whatsapp_pdf_delivery
    return payload unless delivery

    WhatsappDelivery.update(delivery['id'], 'state' => 'rendering', 'pdf_token' => token)
    payload.merge('whatsapp_delivery' => delivery['id'])
  end

  def render_whatsapp_delivery_queued
    render json: { delivery: whatsapp_pdf_delivery['id'], state: 'rendering' }, content_type: 'application/json'
  end
end
