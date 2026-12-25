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
    oldest = oldest_message(page)
    return render_error('There is no message in this chat to go back from.', :unprocessable_entity) unless oldest

    render json: { request: WhatsappPhoneHistory.ask!(dock_number, oldest) }
  rescue WhatsappPhoneHistory::Error, EvolutionApi::Error => e
    render_error(e.message, :service_unavailable)
  end

  def older_answer
    render json: WhatsappPhoneHistory.answer(dock_number, params[:request])
  rescue WhatsappPhoneHistory::Error => e
    render_error(e.message, :service_unavailable)
  end

  private

  # The oldest message the gateway has of the chat, read afresh rather than
  # taken from the browser. A last page can be empty: the one before it was
  # exactly full.
  def oldest_message(page)
    [page, page - 1].select(&:positive?).each do |n|
      lists, = thread_pages(n)
      found = lists.flatten(1).select { |m| m.dig('key', 'id').present? && m['messageTimestamp'].to_i.positive? }
      return found.min_by { |m| m['messageTimestamp'].to_i } if found.any?
    end
    nil
  end
end
