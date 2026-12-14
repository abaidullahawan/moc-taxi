# frozen_string_literal: true

# The company's saved WhatsApp replies (WhatsappTemplate), from the "Reply
# templates" card on Settings → WhatsApp (WhatsappConnectionsController#show).
# The chat dock reads them from WhatsappChatsController#templates.
#
#   POST   create    adds one (title, body)
#   PATCH  update    edits one
#   DELETE destroy   deletes one
#   POST   starters  adds the starter set (WhatsappTemplate::STARTERS) that
#                    the company does not have yet
class WhatsappTemplatesController < ApplicationController
  include WhatsappAdmin

  before_action :require_whatsapp_admin
  before_action :set_template, only: %i[update destroy]

  def create
    template = WhatsappTemplate.new(template_params.merge(company: whatsapp_delivery_company,
                                                          created_by_id: current_user.id,
                                                          updated_by_id: current_user.id))
    if template.save
      back notice: "Template “#{template.title}” was added."
    else
      back alert: template.errors.full_messages.to_sentence
    end
  end

  def update
    if @template.update(template_params.merge(updated_by_id: current_user.id))
      back notice: "Template “#{@template.title}” was saved."
    else
      back alert: @template.errors.full_messages.to_sentence
    end
  end

  def destroy
    @template.destroy!
    back notice: "Template “#{@template.title}” was deleted."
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

  # Only this company's templates.
  def set_template
    @template = WhatsappTemplate.for_company(whatsapp_delivery_company).find_by(id: params[:id])
    back alert: 'That template was not found.' unless @template
  end

  def template_params
    params.require(:whatsapp_template).permit(:title, :body)
  end

  def back(flash)
    redirect_to whatsapp_connection_path(anchor: 'wa-templates'), flash
  end
end
