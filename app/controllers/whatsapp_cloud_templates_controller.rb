# frozen_string_literal: true

# Message templates of an official WhatsApp number (WhatsApp Cloud API), from
# the "Message templates" card on Settings → WhatsApp. Meta keeps them and
# reviews each new one; nothing is stored here.
#
#   GET    settings/whatsapp/numbers/:id/meta-templates   JSON { templates: [...] }
#   POST   settings/whatsapp/numbers/:id/meta-templates   sends a new one for review
#                                                         (WhatsappCloudTemplate)
#   DELETE settings/whatsapp/numbers/:id/meta-templates   deletes one, ?name=
#
# Templates belong to the number's WhatsApp Business Account, so numbers in
# the same account share them. The chat dock's approved list is cached for
# 10 minutes (WhatsappChatsController#cloud_template_list); a change here
# clears it.
class WhatsappCloudTemplatesController < ApplicationController
  include WhatsappAdmin

  before_action :require_whatsapp_admin
  before_action :set_number

  def index
    rows = @number.gateway.message_templates.map do |t|
      body = Array(t['components']).find { |c| c['type'] == 'BODY' }&.dig('text').to_s
      footer = Array(t['components']).find { |c| c['type'] == 'FOOTER' }&.dig('text')
      { name: t['name'], language: t['language'], status: t['status'].to_s, category: t['category'].to_s,
        body: body, footer: footer,
        rejected_reason: (t['rejected_reason'] unless [nil, '', 'NONE'].include?(t['rejected_reason'])) }
    end
    render json: { templates: rows.sort_by { |t| [t[:name], t[:language]] } }
  rescue EvolutionApi::Error => e
    render json: { error: e.message }, status: :service_unavailable
  end

  def create
    attrs = params.require(:template).permit(:name, :category, :language, :body, :footer, examples: [])
    template = WhatsappCloudTemplate.new(attrs.to_h.symbolize_keys)
    return back(alert: template.errors.full_messages.to_sentence) unless template.valid?

    answer = @number.gateway.create_template(template)
    forget_dock_templates
    status = answer['status'].to_s.upcase
    back notice: if status == 'APPROVED'
                   "Template “#{template.name}” was approved by Meta and can be sent now."
                 else
                   "Template “#{template.name}” was sent to Meta for review. It can be sent once it shows Approved " \
                     '(usually within minutes, at most 24 hours).'
                 end
  rescue EvolutionApi::Error => e
    back alert: "Meta did not accept the template: #{e.message}"
  end

  def destroy
    name = params[:name].to_s
    return render(json: { error: 'Which template?' }, status: :unprocessable_entity) unless name.match?(/\A[a-z0-9_]{1,512}\z/)

    @number.gateway.delete_template(name)
    forget_dock_templates
    render json: { deleted: name }
  rescue EvolutionApi::Error => e
    render json: { error: e.message }, status: :unprocessable_entity
  end

  private

  # Only this company's official numbers.
  def set_number
    @number = whatsapp_numbers.find { |n| n.id == params[:id].to_i && n.cloud? }
    return if @number && WhatsappSetting.cloud_api?(whatsapp_delivery_company)

    respond_to do |format|
      format.json { render json: { error: 'That official number was not found.' }, status: :not_found }
      format.html { redirect_to whatsapp_connection_path, alert: 'That official number was not found.' }
    end
  end

  def forget_dock_templates
    whatsapp_numbers.select { |n| n.cloud? && n.waba_id == @number.waba_id }.each do |n|
      WhatsappCache.store.delete("whatsapp-cloud-templates/#{n.instance}")
    end
  end

  def back(flash_message)
    redirect_to whatsapp_connection_path(anchor: 'wa-meta-templates'), flash_message
  end
end
