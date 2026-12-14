# Today's and yesterday's follow-ups for one company, for the activity email
# (DigestMailer#activity) and the PDF attached to it.
#
# Yesterday's come with what was done about them: whether the follow-up was
# marked done, and what happened on the same lead / party that day -- notes
# added, fields changed (deal status, assignee...), the next follow-up booked.
# There is no "outcome" field on a follow-up, so that trail is the outcome.
#
# Reads whatever tenant ActiveRecord is connected to.
class FollowUpBrief
  Item = Struct.new(:id, :at, :name, :phone, :kind, :task, :priority, :assigned, :comment, :done, :outcome,
                    keyword_init: true)

  attr_reader :now

  def initialize(now = Time.zone.now)
    @now = now
  end

  def today
    now.to_date
  end

  def yesterday
    today - 1
  end

  def today_items
    @today_items ||= items_for(today, with_outcome: false)
  end

  def yesterday_items
    @yesterday_items ||= items_for(yesterday, with_outcome: true)
  end

  def any?
    today_items.any? || yesterday_items.any?
  end

  def size
    today_items.size + yesterday_items.size
  end

  # One person's follow-ups, then the next: [[name or nil, items], ...].
  # Items already come sorted that way (items_for), so this only splits them.
  def self.by_assignee(items)
    items.group_by(&:assigned).to_a
  end

  private

  def items_for(date, with_outcome:)
    return [] unless ActiveRecord::Base.connection.data_source_exists?('follow_ups')

    follow_ups = FollowUp.where(date: date.all_day).order(:date, :id).preload(:followable, :task_type).to_a
    return [] if follow_ups.empty?

    users = user_names(follow_ups.map(&:assigned_to_id))
    trail = with_outcome ? trail_for(date, follow_ups) : {}

    items = follow_ups.map do |follow_up|
      target = follow_up.followable
      key = [follow_up.followable_type, follow_up.followable_id]
      Item.new(
        id: follow_up.id, at: follow_up.date,
        name: target_name(follow_up, target), phone: phone_of(target),
        kind: follow_up.followable_type == 'SysUser' ? 'Party' : follow_up.followable_type.to_s.titleize,
        task: follow_up.task_type&.title.presence || follow_up[:task_type].presence,
        priority: follow_up[:priority].to_s.humanize.presence,
        assigned: users[follow_up.assigned_to_id.to_s],
        comment: follow_up.comment.to_s.squish.presence,
        done: follow_up.is_complete?,
        outcome: with_outcome ? outcome_for(follow_up, trail.fetch(key, {})) : []
      )
    end

    # By assignee A-Z (unassigned last), in time order within each person, so
    # the email's first-N cut-off takes whole people rather than a time slice.
    items.each_with_index.sort_by { |item, i| [item.assigned ? 0 : 1, item.assigned.to_s.downcase, i] }.map(&:first)
  end

  # Everything recorded on the followed-up records that day, by record:
  # { [type, id] => { notes: [...], changes: [...], next: FollowUp } }
  def trail_for(date, follow_ups)
    keys = follow_ups.map { |f| [f.followable_type, f.followable_id] }.uniq.select(&:last)
    trail = Hash.new { |hash, key| hash[key] = {} }
    since = date.beginning_of_day

    keys.group_by(&:first).each do |type, list|
      ids = list.map(&:last)

      if ActiveRecord::Base.connection.data_source_exists?('notes')
        Note.where(notable_type: type, notable_id: ids, created_at: date.all_day).order(:created_at).each do |note|
          (trail[[type, note.notable_id]][:notes] ||= []) << note.message.to_s.squish
        end
      end

      PaperTrail::Version.where(item_type: type, item_id: ids, event: 'update', created_at: date.all_day)
                         .order(:id).group_by(&:item_id).each do |id, versions|
        trail[[type, id]][:changes] = change_brief.lines(type, versions)
      end

      # The next follow-up booked for it, from that day on.
      FollowUp.where(followable_type: type, followable_id: ids)
              .where('created_at >= ? AND date > ?', since, date.end_of_day)
              .order(:date).preload(:task_type).each do |follow_up|
        trail[[type, follow_up.followable_id]][:next] ||= follow_up
      end
    end
    trail
  end

  def outcome_for(follow_up, trail)
    lines = []
    lines << 'Marked done' if follow_up.is_complete?
    lines.concat(trail.fetch(:changes, []).first(ActivityFeed::BRIEF_LIMIT))
    trail.fetch(:notes, []).last(2).each { |message| lines << "Note: #{message.truncate(120)}" }
    if (upcoming = trail[:next])
      task = upcoming.task_type&.title.presence || upcoming[:task_type].presence
      lines << "Next follow-up: #{upcoming.date.strftime('%-d %b, %-I:%M %p')}#{" (#{task})" if task}"
    end
    # The follow-up's own comment often is the result ("called, not
    # interested"), so only an empty trail AND no comment is "nothing".
    lines << 'Nothing recorded' if lines.empty? && follow_up.comment.blank?
    lines
  end

  def target_name(follow_up, target)
    kind = follow_up.followable_type.to_s.titleize.presence || 'Record'
    return "#{kind} (removed)" unless follow_up.followable_id
    return "#{kind} ##{follow_up.followable_id} (archived)" unless target

    target.try(:name).presence || target.try(:bill_no).presence || target.try(:title).presence ||
      "#{kind} ##{follow_up.followable_id}"
  end

  def phone_of(target)
    contact = target.try(:contact)
    contact && (contact.mobile.presence || contact.office.presence || contact.home.presence)
  rescue StandardError
    nil
  end

  def change_brief
    @change_brief ||= ChangeBrief.new
  end

  # assigned_to_id is a User id (central database).
  def user_names(ids)
    ids = ids.compact.uniq
    ids.empty? ? {} : User.where(id: ids).pluck(:id, :name).to_h.transform_keys(&:to_s)
  end
end
