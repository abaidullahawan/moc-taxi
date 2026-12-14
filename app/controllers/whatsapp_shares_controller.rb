# frozen_string_literal: true

# GET /whatsapp-share/:document/:id -> the wa.me link for the document's message
# (see WhatsappShare).
#
# The share buttons link here rather than straight to wa.me so that an index
# page does not build a message — items, party, contact — for every row it
# lists, and so the message reflects the record as it is when clicked.
#
# JSON ({ url: } or { error: }) is what the buttons' click handler asks for, so
# a party with no number gets a toast instead of WhatsApp opening. HTML is the
# no-JS fallback: a redirect to wa.me, or back with an alert.
class WhatsappSharesController < ApplicationController
  def show
    key = params[:document].to_s
    record = WhatsappShare.find(key, params[:id])
    return fail_with('That record was not found.', :not_found) unless record
    return fail_with('You are not authorized.', :forbidden) unless readable?(key)
    # A document older than the user may see (HistoryAccess).
    return fail_with(history_refusal_message, :forbidden) unless history_visible?(record)

    share = WhatsappShare.new(record, pos_setting: @pos_setting)
    return fail_with(share.missing_phone_message, :unprocessable_entity) unless share.url

    respond_to do |format|
      format.json { render json: { url: share.url } }
      format.html { redirect_to share.url, allow_other_host: true }
    end
  end

  # POST /whatsapp-share/:document/:id/pdf -> { delivery: } or { error: }
  #
  # Step one of "Send PDF on WhatsApp" (see WhatsappDelivery): checks the
  # record, the party's number and the user's linked WhatsApp number
  # (WhatsappNumber.pick_for), and fixes the party's number, the caption and
  # the sending instance while the request is on this tenant's database. The
  # page then fetches the document's PDF link with ?whatsapp_delivery=.
  def deliver
    key = params[:document].to_s
    record = WhatsappShare.find(key, params[:id])
    return render_error('That record was not found.', :not_found) unless record
    return render_error('You are not authorized.', :forbidden) unless readable?(key)
    return render_error(history_refusal_message, :forbidden) unless history_visible?(record)

    share = WhatsappShare.new(record, pos_setting: @pos_setting)
    return render_error(share.missing_phone_message, :unprocessable_entity) unless share.phone

    number = whatsapp_number
    instance = number.instance
    api = number.gateway
    return render_error(whatsapp_not_linked_message(number), :unprocessable_entity) unless api.connected?
    # Checked before the PDF is rendered, so a number with no WhatsApp fails
    # now rather than after the wait. nil (no answer) goes ahead; the send
    # itself still refuses such a number.
    return render_error("+#{share.phone} is not on WhatsApp.", :unprocessable_entity) if api.on_whatsapp?(share.phone) == false

    id = WhatsappDelivery.create(
      'user_id' => current_user.id, 'company' => whatsapp_delivery_company, 'instance' => instance,
      'document' => key, 'record_id' => record.id, 'phone' => share.phone,
      'caption' => share.pdf_caption, 'file_name' => share.pdf_file_name
    )
    render json: { delivery: id, phone: "+#{share.phone}" }
  rescue EvolutionApi::Error => e
    render_error(e.message, :service_unavailable)
  end

  # POST /whatsapp-share/ledger/:party/:id?from=&to= -> { delivery:, phone:, source: }
  #
  # "Send ledger on WhatsApp" on the users and staffs lists (WhatsappLedger).
  # The same step one as #deliver, for a party's ledger over a date range;
  # source is the ledger list's PDF link for it, which the page then fetches
  # with ?whatsapp_delivery= exactly as for a document.
  def deliver_ledger
    record = WhatsappLedger.find(params[:party], params[:id])
    return render_error('That record was not found.', :not_found) unless record

    party = WhatsappLedger::PARTIES.fetch(params[:party].to_s)
    return render_error('You are not authorized to read this ledger.', :forbidden) unless
      WhatsappShare.readable?(@all_permissions, party[:ledger])

    from = ledger_date(params[:from])
    to   = ledger_date(params[:to])
    return render_error('Please pick valid dates.', :unprocessable_entity) if [from, to].include?(:invalid)
    return render_error('The start date is after the end date.', :unprocessable_entity) if from && to && from > to

    ledger = WhatsappLedger.new(record, from: from, to: to, pos_setting: @pos_setting)
    return render_error(ledger.missing_phone_message, :unprocessable_entity) unless ledger.phone
    unless ledger.entries.exists?
      return render_error("#{ledger.name} has no ledger entries #{ledger.period.sub(/\Aall entries\z/, 'at all')}.",
                          :unprocessable_entity)
    end

    number = whatsapp_number
    instance = number.instance
    api = number.gateway
    return render_error(whatsapp_not_linked_message(number), :unprocessable_entity) unless api.connected?
    return render_error("+#{ledger.phone} is not on WhatsApp.", :unprocessable_entity) if api.on_whatsapp?(ledger.phone) == false

    id = WhatsappDelivery.create(
      'user_id' => current_user.id, 'company' => whatsapp_delivery_company, 'instance' => instance,
      'document' => "#{params[:party]}_ledger", 'record_id' => record.id, 'phone' => ledger.phone,
      'caption' => ledger.caption, 'file_name' => ledger.pdf_file_name
    )
    source = v2_route("v2_#{@pos_setting_sys_type_downcase}_#{party[:ledger]}_path", **ledger.pdf_params)
    render json: { delivery: id, phone: "+#{ledger.phone}", source: source }
  rescue EvolutionApi::Error => e
    render_error(e.message, :service_unavailable)
  end

  # GET /whatsapp-share/ledger/:party/presence?ids=1,2,3 -> { ids: [...] }
  #
  # Which of a list page's parties have a number on WhatsApp, for the badge
  # on their photo. Best effort: no gateway, no link, or no answer is an empty
  # list, never an error, since the page is complete without the badges.
  def ledger_presence
    party = WhatsappLedger::PARTIES[params[:party].to_s]
    return render json: { ids: [] } unless party && EvolutionApi.configured?
    return render json: { ids: [] } unless WhatsappShare.readable?(@all_permissions, [party[:list], party[:ledger]])

    ids = params[:ids].to_s.split(',').map(&:to_i).select(&:positive?).uniq.first(200)
    phones = party[:model].constantize.where(id: ids).includes(:contact)
                          .to_h { |r| [r.id, WhatsappLedger.new(r, pos_setting: @pos_setting).phone] }.compact
    return render json: { ids: [] } if phones.empty?

    api = whatsapp_number.gateway
    return render json: { ids: [] } unless api.connected?

    on = WhatsappLedger.on_whatsapp(api, phones.values)
    render json: { ids: phones.select { |_, phone| on[phone] }.keys }
  rescue EvolutionApi::Error => e
    Rails.logger.warn("[WhatsappShares#ledger_presence] #{e.message}")
    render json: { ids: [] }
  end

  # GET /whatsapp-share/deliveries/:delivery -> { state:, error: }
  def delivery
    record = WhatsappDelivery.find(params[:delivery].to_s)
    unless record && record['user_id'] == current_user.id && record['company'] == whatsapp_delivery_company
      return render_error('That delivery was not found.', :not_found)
    end

    render json: record.slice('state', 'error')
  end

  private

  def render_error(message, status)
    render json: { error: message }, status: status
  end

  def fail_with(message, status)
    respond_to do |format|
      format.json { render json: { error: message }, status: status }
      format.html { redirect_back fallback_location: dashboard_path, alert: message }
    end
  end

  # Same test check_access applies to the record's own pages.
  def readable?(key)
    WhatsappShare.readable?(@all_permissions, WhatsappShare.permission_modules(key))
  end

  # nil for a missing date, :invalid for one that is not a date.
  def ledger_date(value)
    Date.iso8601(value.to_s) if value.present?
  rescue ArgumentError
    :invalid
  end
end
