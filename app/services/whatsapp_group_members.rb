# frozen_string_literal: true

# Who is in each of a number's groups, for "Groups in common" on the dock's
# contact panel (WhatsappChatsController#common_groups).
#
# Evolution keeps no member lists and has no question for "this person's
# groups", so every group is read with its members at once (EvolutionApi#groups
# members: true). That asks WhatsApp for one group photo after another, so it
# is slow on a number in many groups: WhatsappGroupMembersJob does it, and the
# panel answers from what was kept (.kept), asking again while .reading?.
#
# Kept inverted, { address => [group, …] }, so a person is found without
# going through every member. An address is a phone's digits or a private LID
# ("1800…@lid"): most groups list LIDs, with the phone beside it only when
# WhatsApp shares it, so a pair seen in one group finds that person in the
# others (lids).
module WhatsappGroupMembers
  # Older than this, the kept lists still answer but are read again.
  FRESH_FOR = 1.hour
  KEEP = 7.days
  # How long one read may take before another may start.
  READING_FOR = 3.minutes
  # After a failed read, how long before the next is tried.
  ERROR_FOR = 1.minute

  module_function

  # Reads the number's groups again in the background, unless they are fresh,
  # already being read, or have just failed.
  def refresh(number)
    instance = number.instance
    at = kept(instance)&.dig(:at)
    return if at && at > FRESH_FOR.ago
    return if SharedCache.exist?(mark(:error, instance))
    return unless SharedCache.write(mark(:reading, instance), true, expires_in: READING_FOR, unless_exist: true)

    WhatsappGroupMembersJob.perform_later(number.id)
  rescue StandardError => e
    Rails.logger.warn("[WhatsappGroupMembers] #{number.instance} not queued: #{e.class}: #{e.message}")
    SharedCache.delete(mark(:reading, number.instance))
  end

  # From the job.
  def read!(number)
    instance = number.instance
    raw = number.gateway.groups(members: true)
    WhatsappGroupNames.remember(instance, raw)
    WhatsappCache.store.write(key(instance), index(raw), expires_in: KEEP)
    SharedCache.delete(mark(:error, instance))
  rescue EvolutionApi::Error => e
    SharedCache.write(mark(:error, instance), e.message.first(300), expires_in: ERROR_FOR)
  ensure
    SharedCache.delete(mark(:reading, instance))
  end

  # { at:, groups: [raw group without its members], who: { address => [index
  # into groups] }, lids: { phone => lid } }, or nil when never read.
  def kept(instance)
    WhatsappCache.store.read(key(instance))
  end

  def reading?(instance)
    SharedCache.exist?(mark(:reading, instance))
  end

  # The last read's failure, or nil.
  def error(instance)
    SharedCache.read(mark(:error, instance))
  end

  # The raw groups of kept that someone with any of these addresses (phones
  # in international digits, jids) is in.
  def shared(kept, addresses)
    known = addresses.map { |a| WhatsappInbox.phone_of(a) || a }.uniq
    lids = kept[:lids]
    known |= known.filter_map { |a| lids[a] } | lids.filter_map { |phone, lid| phone if known.include?(lid) }
    kept[:who].values_at(*known).compact.flatten.uniq.map { |i| kept[:groups][i] }
  end

  def index(raw)
    raw = raw.select { |g| g['id'].to_s.end_with?('@g.us') }
    who = Hash.new { |h, address| h[address] = [] }
    lids = {}
    raw.each_with_index do |group, i|
      Array(group['participants']).each do |p|
        next unless p.is_a?(Hash)

        # id is a LID with phoneNumber beside it, or a phone with lid beside it.
        all = [p['id'], p['phoneNumber'], p['lid']].map(&:to_s)
        phone = all.filter_map { |a| WhatsappInbox.phone_of(a) }.first
        lid = all.find { |a| a.end_with?('@lid') }
        [phone, lid].compact.each { |address| who[address] << i }
        lids[phone] = lid if phone && lid
      end
    end
    # to_h with no default block: a Hash with one cannot be stored.
    { at: Time.current, groups: raw.map { |g| g.slice('id', 'subject', 'pictureUrl', 'size') },
      who: {}.merge(who), lids: lids }
  end

  # The instance is a whole path segment, so WhatsappCache.forget drops it.
  def key(instance)
    "whatsapp-group-members/#{instance}"
  end

  def mark(kind, instance)
    "whatsapp-group-members-#{kind}/#{instance}"
  end
end
