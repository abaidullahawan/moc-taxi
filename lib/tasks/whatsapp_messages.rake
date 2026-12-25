# frozen_string_literal: true

# Copies chat history from the Evolution gateway's store into the app's own
# whatsapp_messages table (WhatsappMessage), for messages from before the
# table existed. New messages are saved as they happen (the webhook, dock and
# PDF sends) and the lead card tops itself up, so this is a one-off per
# environment; running it again only re-merges what is already there.
#
#   bin/rails whatsapp:backfill_messages                  # every company, 90 days
#   bin/rails whatsapp:backfill_messages COMPANY=production_ews DAYS=30
#
# Reads Evolution's database (findChats / findMessages), not the phone, so
# it sends nothing to WhatsApp and cannot get a number banned. Central
# database only; no tenant switch.
namespace :whatsapp do
  desc 'Save the last DAYS (default 90) of every one-to-one chat on each linked number into whatsapp_messages'
  task backfill_messages: :environment do
    abort 'Evolution API is not configured (EVOLUTION_API_URL / EVOLUTION_API_KEY).' unless EvolutionApi.configured?

    days = (ENV['DAYS'].presence || 90).to_i
    since = days.days.ago
    chat_limit = (ENV['CHATS'].presence || 1000).to_i
    numbers = WhatsappNumber.order(:company, :id)
    numbers = numbers.where(company: ENV['COMPANY']) if ENV['COMPANY'].present?
    states = EvolutionApi.instances

    numbers.each do |number|
      name = "#{number.company} / #{number.label}"
      unless states.dig(number.instance, :state) == 'open'
        puts "#{name}: not linked, skipped"
        next
      end

      chats, saved = WhatsappMessage.backfill(number, since: since, chat_limit: chat_limit,
                                              on_error: ->(jid, e) { warn "#{name}: #{jid}: #{e.message}" })
      puts "#{name}: #{chats} chats, #{saved} messages saved"
    end
  end
end
