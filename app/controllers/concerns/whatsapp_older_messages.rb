# frozen_string_literal: true

# The end of what the gateway has of a chat is not the end of the chat: the
# dock then asks the phone for what came before (WhatsappPhoneHistory). Part
# of WhatsappChatsController, for whoever may read the chat (#require_jid,
# #require_lead_chat).
#
#   POST older?jid=[&alt[]=][&page=]            → { request: }
#   GET  older?jid=[&alt[]=]&request=           → { state:, messages:, more: }
#
# page: the last page the dock has loaded (#messages). Once state is
# 'arrived' the dock reads that page again, which has room for the new ones.
module WhatsappOlderMessages
  extend ActiveSupport::Concern

  def ask_older
    page = params[:page].to_i.clamp(1, WhatsappChatsController::MAX_PAGE)
    oldest, jids = oldest_message(page)
    return render_error('There is no message in this chat to go back from.', :unprocessable_entity) unless oldest

    render json: { request: WhatsappPhoneHistory.ask!(dock_number, oldest, alt: other_address(oldest, jids)) }
  rescue WhatsappPhoneHistory::Error, EvolutionApi::Error => e
    render_error(e.message, :service_unavailable)
  end

  def older_answer
    render json: WhatsappPhoneHistory.answer(dock_number, params[:request])
  rescue WhatsappPhoneHistory::Error => e
    render_error(e.message, :service_unavailable)
  end

  private

  # The oldest message the gateway has of the chat, and the chat's addresses. Read afresh rather than
  # taken from the browser. A last page can be empty: the one before it was
  # exactly full.
  def oldest_message(page)
    [page, page - 1].select(&:positive?).each do |n|
      lists, jids = thread_pages(n)
      found = lists.flatten(1).select { |m| m.dig('key', 'id').present? && m['messageTimestamp'].to_i.positive? }
      return [found.min_by { |m| m['messageTimestamp'].to_i }, jids] if found.any?
    end
    nil
  end

  # The same person's other address: the phone may know the chat by that one.
  def other_address(message, jids)
    own = message.dig('key', 'remoteJid').to_s
    return if own.end_with?('@g.us')

    ([message.dig('key', 'remoteJidAlt')] + jids).find { |jid| jid.present? && jid != own && jid.match?(/@(lid|s\.whatsapp\.net)\z/) }
  end
end
