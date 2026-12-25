# frozen_string_literal: true

# Stickers in the WhatsApp chat dock (WhatsappSticker), part of
# WhatsappChatsController. Anyone who can write in a chat can send one; only
# users with a whole inbox change the company's set.
#
#   GET    stickers       JSON { stickers: [{ id:, url: }], can_edit: }
#   GET    stickers/:id   the picture
#   POST   stickers       adds one: file: (a 512 px WebP or PNG, which the dock
#                         makes from the picture chosen) or message_id: (a
#                         sticker in a chat). JSON { sticker: }
#   DELETE stickers/:id   removes one; those already sent stay in their chats
#   POST   sticker        sends sticker_id: to ?jid= or ?number=; JSON as for
#                         WhatsappChatsController#create
module WhatsappStickerSending
  extend ActiveSupport::Concern

  def stickers
    render json: { stickers: company_stickers.listed.map { |s| sticker_shape(s) }, can_edit: inbox_user? }
  end

  def sticker_image
    row = company_stickers.find_by(id: params[:id]) or return head(:not_found)
    # Never changes: another picture is another id.
    expires_in 1.year, private: true
    send_data row.data, type: row.content_type, disposition: 'inline', filename: "sticker-#{row.id}"
  end

  def add_sticker
    return render_error('Only users with a whole inbox can add stickers.', :forbidden) unless inbox_user?

    bytes = new_sticker_bytes or return
    row = WhatsappSticker.keep(whatsapp_delivery_company, bytes, by: current_user.id)
    return render_error(row.errors.full_messages.first, :unprocessable_entity) if row.errors.any?

    render json: { sticker: sticker_shape(row) }
  rescue EvolutionApi::Error => e
    render_error(file_error_text(e.message), :bad_gateway)
  end

  def remove_sticker
    return render_error('Only users with a whole inbox can remove stickers.', :forbidden) unless inbox_user?

    company_stickers.where(id: params[:id]).delete_all
    render json: { ok: true }
  end

  def send_sticker
    row = company_stickers.find_by(id: params[:sticker_id])
    return render_error('That sticker was removed. Pick another.', :not_found) unless row

    jid = target_jid or return
    result = sent(jid, gateway.send_sticker(number: jid, data: row.data, quoted: quoted_for(jid)))
    keep_sent(result, data: row.data, mime: row.content_type, name: "sticker-#{row.id}", kind: 'sticker')
    render json: result
  rescue EvolutionApi::Error => e
    render_error(e.message, :service_unavailable)
  end

  private

  def company_stickers
    WhatsappSticker.where(company: whatsapp_delivery_company)
  end

  def sticker_shape(row)
    { id: row.id, url: whatsapp_chat_sticker_image_path(row.id) }
  end

  # The bytes #add_sticker keeps; nil after rendering an error.
  def new_sticker_bytes
    id = params[:message_id].to_s
    if id.present?
      if id.match?(/\A[A-Za-z0-9_-]{6,80}\z/)
        bytes = saved_media(id)&.dig(:data) || Base64.decode64(gateway.media(id)['base64'].to_s)
        return bytes if bytes.present?
      end
      render_error('That sticker is no longer on WhatsApp.', :unprocessable_entity)
    elsif !params[:file].respond_to?(:read)
      render_error('Choose a picture first.', :unprocessable_entity)
    elsif params[:file].size > WhatsappSticker::MAX_BYTES
      render_error("Stickers can be at most #{WhatsappSticker::MAX_BYTES / 1.megabyte} MB.", :unprocessable_entity)
    else
      return params[:file].read
    end
    nil
  end
end
