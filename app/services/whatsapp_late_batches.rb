# frozen_string_literal: true

# Minutes in which a number's phone "sent" a batch that was really sent
# earlier: a WhatsApp link that stalls (see WhatsappHealth) later hands the
# gateway the phone's own messages of the missed days all at once, and
# Evolution stamps each with the minute it arrived. On production
# (2026-12-16) one number got ~2,300 of its replies in 12:18-12:21, quoting
# messages from the month before, so every thread showed her replies piled at
# the end ("only her messages") and missing where she wrote them ("only the
# customer's"). The real times are not in the messages, so they cannot be put
# back; the dock marks them (WhatsappChatsController#mark_late).
#
# A batch minute: at least MIN messages sent from the phone (not from the
# app: sent_by_user_id is blank) in one minute, of which at least a third
# say different things. A phone cannot send 30 different messages a minute,
# and a broadcast list sends one text to many: on production since October
# the rule finds only that number's catch-up minutes, never a broadcast
# (51 chats in one minute, one text).
#
# Counted on the app's own copy (WhatsappMessage), which the webhook fills
# for every chat, so a batch spread over hundreds of chats shows in each.
module WhatsappLateBatches
  MIN = 30
  TTL = 10.minutes

  module_function

  # The minutes (Integer unix times, each a minute's start) among minutes
  # that are batch minutes for number (a WhatsappNumber).
  def among(number, minutes)
    minutes = Array(minutes).map { |m| m.to_i - (m.to_i % 60) }.uniq
    return [] if minutes.empty? || number.nil?

    keys = minutes.to_h { |m| ["whatsapp-late/#{number.instance}/#{m}", m] }
    known = WhatsappCache.store.read_multi(*keys.keys)
    unknown = keys.reject { |key, _| known.key?(key) }
    if unknown.any?
      found = batch_minutes(number, unknown.values)
      unknown.each do |key, minute|
        known[key] = found.include?(minute)
        WhatsappCache.store.write(key, known[key], expires_in: TTL)
      end
    end
    keys.filter_map { |key, minute| minute if known[key] }
  end

  def batch_minutes(number, minutes)
    ranges = minutes.map { |m| Time.zone.at(m)...Time.zone.at(m + 60) }
    bucket = Arel.sql("DATE_FORMAT(sent_at, '%Y-%m-%d %H:%i')")
    WhatsappMessage.where(company: number.company, from_me: true, instance: number.instance, sent_by_user_id: nil)
                   .where(ranges.map { 'sent_at >= ? AND sent_at < ?' }.join(' OR ').then { |sql| "(#{sql})" },
                          *ranges.flat_map { |r| [r.begin, r.end] })
                   .group(bucket)
                   .having('COUNT(*) >= ? AND COUNT(DISTINCT body) * 3 >= COUNT(*)', MIN)
                   .pluck(bucket)
                   .map { |s| Time.utc(*s.split(/[- :]/).map(&:to_i)).to_i }
  end
end
