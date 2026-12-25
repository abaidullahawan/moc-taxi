# frozen_string_literal: true

# A WhatsApp number saved under a name from the chat dock ("Save contact",
# WhatsappChatsController#save_contact). The name wins over every other name
# the dock knows for that number -- a lead's or party's, the phone's address
# book, the one they gave themselves -- in the chat list, the thread's group
# senders and @mentions, because someone chose it for exactly this number.
#
# It does not make the number a lead: "Create lead" stays offered over the
# chat (WhatsappInbox.chat's crm: is leads, customers and suppliers only).
#
# on_phones: { instance => ISO time } for each linked phone it was also saved
# in (WhatsappPhoneContacts); phone_error: why the last try to do that failed.
#
# Central database, like WhatsappMessage, over utf8mb4. `company` is the
# tenant's connection key.
class WhatsappContact < ApplicationRecord
  establish_connection(
    ActiveRecord::Base.configurations.configs_for(env_name: Rails.env, name: 'primary')
                      .configuration_hash.merge(encoding: 'utf8mb4', collation: 'utf8mb4_unicode_ci')
  )

  MAX_NAME = 100
  PHONE = /\A\d{8,15}\z/

  validates :company, presence: true
  validates :phone, format: { with: PHONE, message: 'must be a full international number' }
  validates :name, presence: true, length: { maximum: MAX_NAME }

  before_validation do
    self.name = name.to_s.gsub(/[[:cntrl:]]/, ' ').squish.presence
    self.tail = phone.to_s.last(10)
  end

  # { last 10 digits => name } for phones (any form; matched on their last 10
  # digits, as the CRM's numbers are).
  def self.names_for(company, phones)
    tails = Array(phones).filter_map { |p| p.to_s.gsub(/\D/, '').last(10).presence }.select { |t| t.length == 10 }.uniq
    return {} if company.blank? || tails.empty?

    where(company: company.to_s, tail: tails).pluck(:tail, :name).to_h
  rescue ActiveRecord::ActiveRecordError => e
    Rails.logger.warn("[WhatsappContact] names not read: #{e.message}")
    {}
  end

  # scope's rows whose column has every word of term, in any order, as
  # WhatsApp's search matches: "khan ali" finds "Ali Raza Khan". For the
  # dock's search, over any table; column is ours, never the user's.
  MAX_WORDS = 6

  def self.with_words(scope, column, term)
    field = scope.arel_table[column]
    term.to_s.split.first(MAX_WORDS).reduce(scope) do |found, word|
      found.where(field.matches("%#{sanitize_sql_like(word)}%"))
    end
  end

  # The last 10 digits of the company's contacts named like term, for the
  # dock's chat search.
  def self.tails_named(company, term, limit: 200)
    with_words(where(company: company.to_s), :name, term).limit(limit).pluck(:tail).to_set
  rescue ActiveRecord::ActiveRecordError => e
    Rails.logger.warn("[WhatsappContact] not searched: #{e.message}")
    Set.new
  end

  # Saves (or renames) phone as name for company.
  def self.save_for!(company, phone, name, user: nil)
    contact = find_or_initialize_by(company: company.to_s, phone: phone.to_s)
    contact.assign_attributes(name: name, saved_by_user_id: user&.id || contact.saved_by_user_id)
    contact.save!
    contact
  rescue ActiveRecord::RecordNotUnique
    find_by!(company: company.to_s, phone: phone.to_s).tap { |c| c.update!(name: name) }
  end

  def saved_on?(instance)
    (on_phones || {}).key?(instance.to_s)
  end

  def saved_on!(instance)
    update!(on_phones: (on_phones || {}).merge(instance.to_s => Time.current.iso8601), phone_error: nil)
  end

  def phone_failed!(message)
    update!(phone_error: message.to_s.first(255))
  end
end
