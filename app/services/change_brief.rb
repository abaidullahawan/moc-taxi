# What a run of PaperTrail updates changed on one record, field by field:
#   ["Deal status: Contacted → Interested", "Assigned to: Ali → Sara"]
# An attribute edited several times shows its first "before" and last "after";
# one that ended where it started is left out.
#
# Used by ActivityFeed (the activity email) and FollowUpBrief (what was done on
# yesterday's follow-ups). Reads whatever tenant ActiveRecord is connected to;
# keep one instance per email so its name lookups are shared.
class ChangeBrief
  YAML_CLASSES = LogsHelper::YAML_PERMITTED_CLASSES

  # Bookkeeping columns nobody needs told about. assigned_at only ever moves
  # with assigned_to_id, which already says it.
  SKIP = %w[id created_at updated_at deleted_at created_by updated_by code new_column_name
            cms_data encrypted_password reset_password_token is_read assigned_at].freeze

  # Where the column name says something else than the screen does (see
  # lead-status column names: "Deal status" is lead_status_id).
  LABELS = {
    'lead_status_id' => 'Deal status',
    'client_status_id' => 'Client status',
    'assigned_to_id' => 'Assigned to',
    'sys_user_id' => 'Party',
    'is_complete' => 'Done',
    'total_bill' => 'Total'
  }.freeze

  LONG = 30

  def initialize
    @names = {}
  end

  # `versions`: one record's versions, oldest first. Only updates count.
  def lines(type, versions)
    klass = type.to_s.safe_constantize
    merged = {}
    versions.each do |version|
      next unless version.event == 'update'

      changes_of(version).each do |attr, pair|
        next if SKIP.include?(attr) || !pair.is_a?(Array) || pair.size != 2

        merged[attr] = merged.key?(attr) ? [merged[attr].first, pair.last] : pair
      end
    end

    merged.filter_map do |attr, (before, after)|
      from = display(klass, attr, before)
      to = display(klass, attr, after)
      next if from == to

      # Comments and other free text: the new wording alone, not both essays.
      if from.length > LONG || to.length > LONG
        "#{label(klass, attr)}: #{to.truncate(90)}"
      else
        "#{label(klass, attr)}: #{from} → #{to}"
      end
    end
  end

  private

  def changes_of(version)
    data = YAML.safe_load(version.object_changes.to_s, permitted_classes: YAML_CLASSES, aliases: true)
    data.is_a?(Hash) ? data : {}
  rescue StandardError
    {}
  end

  def label(klass, attr)
    LABELS[attr] || klass&.human_attribute_name(attr.delete_suffix('_id')) || attr.delete_suffix('_id').humanize
  end

  def display(klass, attr, value)
    return '—' if value.nil? || value == ''
    return value ? 'Yes' : 'No' if [true, false].include?(value)

    if klass && (enum = klass.defined_enums[attr])
      key = enum.key?(value.to_s) ? value.to_s : enum.key(value) || enum.key(value.to_s) || enum.key(value.to_i)
      return key.to_s.humanize if key
    end
    if klass && (reflection = reflection_for(klass, attr))
      return name_of(reflection.klass, value)
    end

    case value
    # DateTime is a Date, so times first.
    when Time, DateTime, ActiveSupport::TimeWithZone then value.in_time_zone.strftime('%-d %b %Y, %-I:%M %p')
    when Date then value.strftime('%-d %b %Y')
    when Numeric then ActiveSupport::NumberHelper.number_to_delimited(value.to_f == value.to_i ? value.to_i : value.to_f.round(2))
    else value.to_s.squish
    end
  end

  def reflection_for(klass, attr)
    klass.reflect_on_all_associations(:belongs_to).find { |r| !r.polymorphic? && r.foreign_key.to_s == attr }
  rescue StandardError
    nil
  end

  def name_of(klass, id)
    @names[[klass.name, id]] ||= begin
      column = %w[name title bill_no code].find { |c| klass.column_names.include?(c) }
      (column && klass.unscoped.where(id: id).pick(column).presence) || "##{id}"
    rescue StandardError
      "##{id}"
    end
  end
end
