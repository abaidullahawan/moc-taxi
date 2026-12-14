# frozen_string_literal: true

# Makes the lead for a WhatsApp number's first message (WhatsappAutoLead), on
# the company's own database. Nothing happens when the company has turned
# automatic leads off since, or the number already belongs to a lead,
# customer or supplier (WhatsappLeadMaker).
#
# Runs under ActiveJobTenantLock (it switches tenant databases).
class WhatsappLeadJob < ApplicationJob
  queue_as :default

  def perform(company, phone, name = nil)
    setting = WhatsappSetting.find_by(company: company)
    return unless setting&.auto_leads?

    ActiveRecord::Base.establish_connection(company.to_sym)
    result = WhatsappLeadMaker.call(phone, name: name, setting: setting, via: 'WhatsApp (automatic)')
    Rails.logger.info("[WhatsappLeadJob] #{company} +#{phone}: #{result.status}#{" lead #{result.lead.id}" if result.lead}" \
                      "#{" (#{result.error})" if result.status == :failed}")
  end
end
