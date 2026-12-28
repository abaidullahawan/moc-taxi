# frozen_string_literal: true

# A chat someone archived in the WhatsApp dock, for everyone who sees it. It
# stays under "Archived" until someone unarchives it: a new message does not
# bring it back, nor does a new login or linking the phone again.
#
# A person's chat is archived on the number it was archived on: the same
# customer writing to another of the company's numbers still shows there. A
# group is the same group on every number, so it is archived on all of them.
#
# The app's own, as WhatsApp's archive cannot be read: Evolution 2.3.7 drops
# the flag from history sync and chats.update, and stores no such column. A
# chat archived on the phone therefore still shows here until it is archived
# here once; archiving here also does so on the phone (EvolutionApi#archive_chat).
#
# jids: every address of the chat (its LID and its phone, WhatsappInbox.chats
# :jids), any of which finds it. WhatsApp may later file the chat under one
# not known when it was archived, so .mark adds those it sees.
#
# Central database, like WhatsappPin; `company` is the tenant's connection key.
class WhatsappArchivedChat < ApplicationRecord
  establish_connection(
    ActiveRecord::Base.configurations.configs_for(env_name: Rails.env, name: 'primary')
                      .configuration_hash.merge(encoding: 'utf8mb4', collation: 'utf8mb4_unicode_ci')
  )

  serialize :jids, coder: JSON

  class << self
    # Sets archived: on chats (WhatsappInbox.chats' hashes) of the number.
    def mark(number, chats)
      found = by_jid(number)
      chats.each do |chat|
        row = chat[:jids].lazy.filter_map { |jid| found[jid.to_s]&.first }.first
        chat[:archived] = !row.nil?
        row&.learn(chat[:jids])
      end
    end

    # Archives (or with archived: false unarchives) the chat with these addresses.
    def set!(number, jids, archived:, by: nil)
      jids = Array(jids).map(&:to_s).compact_blank.uniq
      return if jids.empty?

      rows = by_jid(number).values_at(*jids).compact.flatten.uniq
      return rows.each(&:destroy!) unless archived
      return rows.first.learn(jids) if rows.any?

      create!(company: number.company, instance: number.instance, jids: jids, archived_at: Time.current,
              archived_by_id: by&.id, archived_by_name: (by&.name.presence || by&.email.to_s.split('@').first)&.first(100))
    end

    private

    # { address => its rows }, of the number's own chats and the company's
    # groups; none before the migration has run.
    def by_jid(number)
      return {} unless table_exists?

      where(company: number.company).order(:id).each_with_object({}) do |row, found|
        row.jids.each do |jid|
          (found[jid] ||= []) << row if row.instance == number.instance || jid.end_with?('@g.us')
        end
      end
    end
  end

  # Never fails the list that is being marked.
  def learn(addresses)
    all = jids | addresses.map(&:to_s)
    update!(jids: all) if all != jids
  rescue ActiveRecord::ActiveRecordError => e
    Rails.logger.warn("[WhatsappArchivedChat] #{id} addresses not kept: #{e.message}")
  end
end
