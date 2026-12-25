# frozen_string_literal: true

# Call logs (v2/zerobase/call_logs): numbers in one shape, and the company's
# side of a call when the phone did not send it.
module CallLogsHelper
  # The same number, however the phone's call log wrote it: a Pakistani
  # mobile as "0300 1234567" ("923001234567", "+92 300…", "3001234567" and
  # "03001234567" all read alike), any other country as "+966500292704".
  # Anything else (a short code, "unknown") is shown as it came.
  def call_log_phone(raw)
    text = raw.to_s.strip
    digits = text.gsub(/\D/, '')
    local = if digits.match?(/\A923\d{9}\z/) then "0#{digits[2..]}"
            elsif digits.match?(/\A03\d{9}\z/) then digits
            elsif digits.match?(/\A3\d{9}\z/) then "0#{digits}"
            end
    return "#{local[0, 4]} #{local[4..]}" if local
    return "+#{digits.delete_prefix('00')}" if text.start_with?('+', '00') && digits.length >= 8

    text
  end

  # Our side of the call: [number, how it is known] -- the number the phone
  # sent (:sent), else the agent's phone on their profile (:profile), else the
  # phone of the WhatsApp number they are assigned to (:whatsapp), which is
  # the work phone the app runs on; nil when none is known. The last two are
  # only shown, never saved: a phone with two SIMs may have used the other.
  def call_log_our_line(record)
    return [record.own_number, :sent] if record.own_number.present?

    user = record.user
    return unless user
    return [user.phone, :profile] if user.try(:phone).present?

    phone = call_log_whatsapp_phones[user.id]
    [phone, :whatsapp] if phone
  end

  # The lead whose number the other party's is: the one the call was linked
  # to when it was saved (CallLog#lead), else one found now by the number's
  # last 10 digits, for a call logged before the lead was made. nil when the
  # number is no lead's. Each number is looked up once per page.
  def call_log_lead(record)
    return record.lead if record.lead_id && record.lead

    tail = CallLog.normalize_phone_tail(record.phone_number)
    return unless tail&.length == 10

    @call_log_leads ||= {}
    return @call_log_leads[tail] if @call_log_leads.key?(tail)

    @call_log_leads[tail] = Contact.where(contactable_type: 'Lead').where("#{WhatsappInbox::CRM_MOBILE_SQL} = ?", tail)
                                   .order(id: :desc).limit(3).filter_map(&:contactable).first
  end

  # { user_id => phone } of the company's WhatsApp numbers, read once per page.
  def call_log_whatsapp_phones
    @call_log_whatsapp_phones ||= begin
      company = Thread.current[:ar_connection_key].to_s.presence || Rails.env
      WhatsappNumber.for_company_key(company).where.not(phone: [nil, '']).order(:id)
                    .each_with_object({}) { |n, map| n.assigned_user_ids.each { |uid| map[uid] ||= n.phone } }
    rescue ActiveRecord::ActiveRecordError => e
      Rails.logger.warn("[CallLogsHelper] WhatsApp numbers: #{e.class}: #{e.message}")
      {}
    end
  end
end
