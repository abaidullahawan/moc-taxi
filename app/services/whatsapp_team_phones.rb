# frozen_string_literal: true

# Whether a phone is the company's own: one of its WhatsApp numbers
# (WhatsappNumber#phone) or a team member's (User#phone).
#
# Those people write to the company's numbers too, above all to answer a new
# lead alert (LeadAgentAlertJob). They are not customers: no lead is made
# (WhatsappAutoLead) and no welcome is sent (WhatsappWelcome). Without this an
# agent's "ok" became a new lead, which was given to an agent, who was
# alerted...
#
# Central database only (users and whatsapp_numbers), so the webhook may ask.
module WhatsappTeamPhones
  module_function

  # company: the tenant's connection key ("production_ews").
  def include?(company, phone)
    tail = LeadIntake.phone_tail(phone)
    return false unless tail

    WhatsappNumber.for_company_key(company).pluck(:phone).any? { |p| LeadIntake.phone_tail(p) == tail } ||
      member?(company.to_s, tail)
  end

  # users is shared by every company, so the match has to be on this one's.
  # The default database is no company of its own: anyone counts there.
  def member?(company, tail)
    ids = User.where.not(phone: [nil, '']).pluck(:id, :phone).select { |_, p| LeadIntake.phone_tail(p) == tail }.map(&:first)
    return false if ids.empty?
    return true if company == Rails.env.to_s

    tenant = company.delete_prefix("#{Rails.env}_")
    User.where(id: ids).any? { |u| [u.company_type, u.superAdmin&.company_type, *Array(u.company_list)].include?(tenant) }
  end
end
