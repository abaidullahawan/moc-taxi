# frozen_string_literal: true

# Reads who is in each of a number's groups (WhatsappGroupMembers), for the
# contact panel's "Groups in common". On `pdf`, as someone has the panel open.
#
# Without the tenant lock: it touches only the central whatsapp_numbers and
# the gateway, never a tenant database. Not retried: opening a panel after
# WhatsappGroupMembers::ERROR_FOR tries again.
class WhatsappGroupMembersJob < ApplicationJob
  queue_as :pdf
  self.tenant_lock = false
  sidekiq_options retry: false if respond_to?(:sidekiq_options)

  def perform(number_id)
    number = WhatsappNumber.find_by(id: number_id)
    WhatsappGroupMembers.read!(number) if number && !number.cloud?
  end
end
