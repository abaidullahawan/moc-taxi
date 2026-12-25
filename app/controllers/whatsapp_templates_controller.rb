# frozen_string_literal: true

# The company's saved WhatsApp replies (WhatsappTemplate), from the "Reply
# templates" card on Settings → WhatsApp (WhatsappConnectionsController#show).
# The chat dock reads them from WhatsappChatsController#templates.
#
#   POST   create    adds one (title, body, and media: a photo or PDF)
#   PATCH  update    edits one; a new media file replaces the old one,
#                    remove_media=1 drops it
#   DELETE destroy   deletes one
#   POST   starters  adds the starter set (WhatsappTemplate::STARTERS) that
#                    the company does not have yet
#   GET    media     a template's photo / PDF, for the chat dock to attach.
#                    Anyone of the company with the dock, like
#                    WhatsappChatsController#templates; not only admins.
class WhatsappTemplatesController < ApplicationController
  include WhatsappAdmin

  before_action :require_whatsapp_admin, except: :media
  before_action :set_template, only: %i[update destroy]

  def create
    template = WhatsappTemplate.new(template_params.merge(company: whatsapp_delivery_company,
                                                          created_by_id: current_user.id,
                                                          updated_by_id: current_user.id))
    apply_media(template)
    if template.save
      back notice: "Template “#{template.title}” was added."
    else
      back alert: template.errors.full_messages.to_sentence
    end
  end

  def update
    @template.assign_attributes(template_params.merge(updated_by_id: current_user.id))
    apply_media(@template)
    if @template.save
      back notice: "Template “#{@template.title}” was saved."
    else
      back alert: @template.errors.full_messages.to_sentence
    end
  end

  def destroy
    @template.destroy!
    back notice: "Template “#{@template.title}” was deleted."
  end

  # The file never changes under one URL: the dock asks with ?v=<updated_at>.
  # Only the four kinds WhatsappTemplate accepts (read from the bytes) are
  # ever stored, so photos and PDFs open inline safely.
  def media
    template = WhatsappTemplate.where(company: whatsapp_delivery_company).where.not(media_type: nil).find_by(id: params[:id])
    return head(:not_found) unless template

    expires_in 1.day, private: true
    send_data template.media_data, type: template.media_type, disposition: 'inline', filename: template.media_name
  end

  def starters
    added = WhatsappTemplate.add_starters(whatsapp_delivery_company, user_id: current_user.id)
    if added.positive?
      back notice: "#{added} starter #{'template'.pluralize(added)} added. Edit them to fit your business."
    else
      back notice: 'You already have every starter template.'
    end
  end

  private

  # Only this company's templates, the whole row, so the file can be replaced
  # or removed.
  def set_template
    @template = WhatsappTemplate.for_company(whatsapp_delivery_company).find_by(id: params[:id])
    back alert: 'That template was not found.' unless @template
  end

  def template_params
    params.require(:whatsapp_template).permit(:title, :body)
  end

  # A chosen file replaces the template's media; "Remove attachment" drops it.
  def apply_media(template)
    file = params.dig(:whatsapp_template, :media)
    if file.respond_to?(:read)
      template.attach_media(file)
    elsif params.dig(:whatsapp_template, :remove_media) == '1'
      template.remove_media
    end
  end

  def back(flash)
    redirect_to whatsapp_connection_path(anchor: 'wa-templates'), flash
  end
end
