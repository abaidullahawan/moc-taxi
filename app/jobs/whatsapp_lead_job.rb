# frozen_string_literal: true

# Makes the lead for a WhatsApp number's first message (WhatsappAutoLead), on
# the company's own database. Nothing happens when the company has turned
# automatic leads off since (for the whole company, or for the number the
# message came to), or the number already belongs to a lead, customer or
# supplier (WhatsappLeadMaker). The lead's "created via" names the company
# number it wrote to.
#
# number_id: the WhatsappNumber messaged; nil for jobs queued before it was
# passed, which only check the company setting.
#
# Runs under ActiveJobTenantLock (it switches tenant databases).
class WhatsappLeadJob < ApplicationJob
  queue_as :default

  def perform(company, phone, name = nil, number_id = nil)
    setting = WhatsappSetting.find_by(company: company)
    return unless setting&.auto_leads?

    number = WhatsappNumber.find_by(id: number_id, company: company) if number_id
    return if number && !number.auto_leads?

    ActiveRecord::Base.establish_connection(company.to_sym)
    via = number ? "WhatsApp (automatic, #{number.label})" : 'WhatsApp (automatic)'
    result = WhatsappLeadMaker.call(phone, name: name, setting: setting, via: via)
    Rails.logger.info("[WhatsappLeadJob] #{company} +#{phone}: #{result.status}#{" lead #{result.lead.id}" if result.lead}" \
                      "#{" (#{result.error})" if result.status == :failed}")
  end
end
