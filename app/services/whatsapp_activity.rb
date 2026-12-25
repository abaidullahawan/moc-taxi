# frozen_string_literal: true

# Who on the team sent what on WhatsApp: Settings → WhatsApp's "Team
# activity" card. Counts the company's outgoing messages in the app's own copy
# (WhatsappMessage) by the user who sent them from the app (sent_by_user_id:
# the chat dock, the lead card, "Send PDF on WhatsApp").
#
# Messages with no user are grouped as one row: typed on the phone itself, or
# sent by the app on its own (the welcome message).
#
#   WhatsappActivity.for('production_ews', numbers: numbers)
#   # => [Row(user_id: 7, name: 'Ali', today: 3, week: 40, month: 120,
#   #         chats: 35, last_at: Time, numbers: ['Sales']), ...]
#
# Busiest first, the no-user row last. Covers the last DAYS days; "today"
# and "week" are in the app's office zone (EmailSchedule::ZONE).
class WhatsappActivity
  DAYS = 30
  Row = Struct.new(:user_id, :name, :today, :week, :month, :chats, :last_at, :numbers, keyword_init: true)

  # numbers: the company's WhatsappNumbers, to name the ones each person used.
  def self.for(company, numbers: [], now: Time.current)
    zone = ActiveSupport::TimeZone[EmailSchedule::ZONE] || Time.zone
    today = now.in_time_zone(zone).beginning_of_day
    week = today - 6.days
    labels = numbers.to_h { |n| [n.id, n.label] }

    conn = WhatsappMessage.connection
    grouped = WhatsappMessage.where(company: company.to_s, from_me: true, sent_at: (now - DAYS.days)..)
                             .group(:sent_by_user_id, :whatsapp_number_id)
                             .pluck(:sent_by_user_id, :whatsapp_number_id, Arel.sql('COUNT(*)'),
                                    Arel.sql("SUM(sent_at >= #{conn.quote(week)})"),
                                    Arel.sql("SUM(sent_at >= #{conn.quote(today)})"),
                                    Arel.sql('COUNT(DISTINCT remote_jid)'), Arel.sql('MAX(sent_at)'))
    return [] if grouped.empty?

    names = User.where(id: grouped.filter_map(&:first).uniq).pluck(:id, :name, :email)
                .to_h { |id, name, email| [id, name.presence || email.to_s.split('@').first] }

    rows = grouped.group_by(&:first).map do |user_id, list|
      Row.new(
        user_id: user_id,
        name: user_id ? (names[user_id] || 'Removed user') : nil,
        month: list.sum { |r| r[2].to_i }, week: list.sum { |r| r[3].to_i }, today: list.sum { |r| r[4].to_i },
        chats: list.sum { |r| r[5].to_i },
        last_at: list.filter_map { |r| r[6] }.max&.then { |t| t.is_a?(Time) ? t : Time.zone.parse(t.to_s) },
        numbers: list.filter_map { |r| labels.fetch(r[1], 'Removed number') if r[1] }.uniq
      )
    end
    rows.sort_by { |r| [r.user_id ? 0 : 1, -r.month, r.name.to_s] }
  end
end
