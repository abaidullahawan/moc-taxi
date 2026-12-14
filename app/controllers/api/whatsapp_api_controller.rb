# frozen_string_literal: true

module Api
  # WhatsApp messages with leads, for an app that shows the chat history and
  # sends from the agent's linked number. Callers log in via
  # POST /api/auth/login and send the token.
  #
  #   GET  /api/whatsapp/messages?updated_since= | ?cursor=   messages sent or received
  #                                    on the company's numbers, new ones and status
  #                                    ticks, oldest change first (ApiChangeFeed)
  #   POST /api/leads/:lead_id/whatsapp   { "text": "..." , "to": optional }
  #                                    send a text to the lead from the caller's number
  #
  # Messages come from the CRM's own copy (WhatsappMessage), which the
  # gateway's webhook, the chat dock and the lead card fill. A message is
  # matched to a lead by the other party's phone against the leads' mobile,
  # home and office numbers (last 10 digits); lead_id is null when no lead
  # has that number. The admin tier gets every message of the company's
  # numbers; anyone else only those with leads they hold now.
  #
  # Sending goes out from the number the user sends from in the CRM
  # (WhatsappNumber.pick_for: their assigned number, else the company's
  # default) and shows in the CRM's chat dock and lead card, under the user.
  # It takes an Idempotency-Key, so a retry never sends the text twice.
  class WhatsappApiController < ApplicationController
    include ApiTokenAuthenticatable
    include ApiLeadAccess
    include ApiChangeFeed
    include ApiIdempotency
    api_token_auth only: %i[messages create]

    before_action :require_lead_access!
    idempotent only: %i[create]

    MAX_TEXT = WhatsappChatsController::MAX_TEXT
    PHONE_COLUMNS = %w[mobile home office].freeze

    # GET /api/whatsapp/messages
    def messages
      rows, next_cursor, has_more = change_feed_page(WhatsappMessage.where(company: company_key),
                                                     table: 'whatsapp_messages')
      return if performed?

      leads = leads_for_phones(rows.filter_map(&:phone).uniq)
      rows = rows.select { |row| leads[row.phone] } unless admin_tier?
      numbers = WhatsappNumber.where(id: rows.filter_map(&:whatsapp_number_id).uniq).index_by(&:id)
      senders = User.with_deleted.where(id: rows.filter_map(&:sent_by_user_id).uniq).pluck(:id, :name).to_h

      render json: {
        messages: rows.map { |row| message_json(row, leads[row.phone], numbers[row.whatsapp_number_id], senders) },
        next_cursor: next_cursor,
        has_more: has_more
      }
    end

    # POST /api/leads/:lead_id/whatsapp
    #   text: the message (required, at most MAX_TEXT characters)
    #   to:   one of the lead's numbers; the lead's first mobile if left out
    def create
      lead = lead_scope.preload(:contact).find_by(id: params[:lead_id])
      return render json: { message: 'Lead not found.' }, status: :not_found unless lead

      text = params[:text].to_s.strip
      return invalid('text', 'Type a message first.') if text.blank?
      return invalid('text', "Messages can be at most #{MAX_TEXT} characters.") if text.length > MAX_TEXT

      phones = lead_numbers(lead)
      return invalid('to', 'This lead has no mobile number.') if phones.empty?

      phone = phones.first
      if params[:to].present?
        phone = WhatsappShare.normalize_phone(params[:to])
        return invalid('to', 'to must be one of the lead’s numbers.', allowed: phones) unless phones.include?(phone)
      end

      number = WhatsappNumber.pick_for(WhatsappNumber.for_company(company_key), @current_api_user)
      gateway = number.gateway
      unless gateway.state == 'open'
        return render json: { error: 'whatsapp_not_linked',
                              message: "The WhatsApp number “#{number.label}” is not linked. Link it under Settings → WhatsApp." },
                      status: :conflict
      end
      return invalid('to', "+#{phone} is not on WhatsApp.", error: 'not_on_whatsapp') if gateway.on_whatsapp?(phone) == false

      sent = gateway.send_text(number: "#{phone}@s.whatsapp.net", text: text)
      WhatsappMessage.store(number, sent, phone: phone, sent_by: @current_api_user.id)
      row = WhatsappMessage.find_by(instance: number.instance, message_id: sent.dig('key', 'id').to_s)

      render json: {
        whatsapp_message: row ? message_json(row, lead, number, { @current_api_user.id => @current_api_user.name }) :
          { message_id: sent.dig('key', 'id'), lead_id: lead.id, direction: 'out', client_number: phone, text: text }
      }, status: :created
    rescue EvolutionApi::Error => e
      render json: { error: 'whatsapp_unavailable', message: e.message }, status: :bad_gateway
    end

    private

    # The tenant's connection key, as the CRM files its WhatsApp numbers and
    # messages under (WhatsappPdfDelivery#whatsapp_delivery_company).
    def company_key
      Thread.current[:ar_connection_key].to_s.presence || Rails.env
    end

    # { phone => Lead } for these international numbers: the user's leads
    # first, then (admin tier) any lead; the most recently changed wins.
    def leads_for_phones(phones)
      tails = phones.map { |p| p.to_s.last(10) }.select { |t| t.length == 10 }.uniq
      return {} if tails.empty?

      conditions = PHONE_COLUMNS.flat_map do |col|
        tails.map { |tail| ApplicationRecord.sanitize_sql_array(["#{digits_sql(col)} LIKE ?", "%#{tail}%"]) }
      end
      contacts = Contact.where(contactable_type: 'Lead', contactable_id: lead_scope.select(:id))
                        .where(conditions.join(' OR '))
                        .order(updated_at: :desc).to_a
      leads = Lead.where(id: contacts.map(&:contactable_id).uniq).index_by(&:id)

      phones.each_with_object({}) do |phone, found|
        tail = phone.to_s.last(10)
        contact = contacts.find do |c|
          leads[c.contactable_id] && PHONE_COLUMNS.any? { |col| contact_numbers(c[col]).any? { |n| n.last(10) == tail } }
        end
        found[phone] = leads[contact.contactable_id] if contact
      end
    end

    def digits_sql(column)
      "REPLACE(REPLACE(REPLACE(REPLACE(REPLACE(contacts.#{column}, '-', ''), ' ', ''), '+', ''), '(', ''), ')', '')"
    end

    # A phone field's numbers in international digits; a field can hold two.
    def contact_numbers(raw)
      raw.to_s.split(%r{[,/;]|\bor\b}).filter_map { |part| WhatsappShare.normalize_phone(part) }
         .select { |n| n.length >= 10 }
    end

    # The numbers a message may go to: the lead's mobile field(s).
    def lead_numbers(lead)
      contact_numbers(lead.contact&.mobile).uniq
    end

    # direction: "in" (from the client) or "out" (from one of the company's
    # numbers). agent_number: that company number; sent_by: the CRM user who
    # sent an outgoing message from the CRM or this API, null for one sent
    # from the phone itself. status: sent / delivered / read for outgoing.
    def message_json(row, lead, number, senders)
      {
        id: row.id,
        message_id: row.message_id,
        lead_id: lead&.id,
        lead_name: lead&.name,
        direction: row.from_me ? 'out' : 'in',
        agent_number: number&.phone,
        agent_number_label: number&.label,
        client_number: row.phone,
        client_whatsapp_name: row.push_name,
        sent_by_id: row.sent_by_user_id,
        sent_by_name: senders[row.sent_by_user_id],
        kind: row.kind,
        text: row.body.presence,
        media: row.media,
        file_name: row.file_name,
        status: row.status,
        sent_at: row.sent_at&.iso8601,
        updated_at: row.updated_at&.iso8601
      }
    end

    def invalid(field, message, error: 'invalid', **extra)
      render json: { error: error, field: field, message: message, **extra }, status: :unprocessable_entity
    end
  end
end
