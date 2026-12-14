# Turns a company's PaperTrail versions into the lines of an activity email
# (ActivityAlertJob, DigestMailer#activity): one line per record, however many
# times it changed in the window, grouped into sections by kind.
#
# Reads whatever tenant ActiveRecord is connected to.
class ActivityFeed
  # brief: what an edit changed, field by field (ChangeBrief); empty for new
  # and deleted records.
  Change = Struct.new(:section, :action, :title, :detail, :amount, :by, :at, :brief, keyword_init: true)

  # Lines of `brief` an email shows per record; the rest is "+N more".
  BRIEF_LIMIT = 4

  # object / object_changes are YAML with timestamps in them; see LogsHelper.
  YAML_CLASSES = LogsHelper::YAML_PERMITTED_CLASSES

  def initialize(versions)
    @versions = versions
  end

  # [[section, [Change, ...]], ...] in a stable order: sales first, then the
  # rest alphabetically. Records created and deleted inside the window are
  # left out -- nothing happened, as far as the owner is concerned.
  def sections
    changes.group_by(&:section).sort_by { |section, _| [section.start_with?('Sale') ? 0 : 1, section] }
  end

  def changes
    @changes ||= begin
      grouped = @versions.group_by { |version| [version.item_type, version.item_id] }
      rows = grouped.filter_map do |(type, id), list|
        events = list.map(&:event)
        next if events.first == 'create' && events.include?('destroy')

        [type, id, list, events, attributes_for(type, id, list.last)]
      end
      # Party / expense-type names in one query each, from the loaded rows.
      @parties = lookup(SysUser, :name, rows.map { |row| row[4]['sys_user_id'] })
      @expense_types = lookup(ExpenseType, :title, rows.map { |row| row[4]['expense_type_id'] })

      rows.map do |type, id, list, events, attrs|
        edits = events.count('update')
        action = if events.include?('destroy') then 'Deleted'
                 elsif events.first == 'create' then 'New'
                 else edits > 1 ? "Edited #{edits}×" : 'Edited'
                 end
        brief = action.start_with?('Edited') ? change_brief.lines(type, list) : []
        Change.new(section: section_for(type, attrs), action: action, title: title_for(type, id, attrs),
                   detail: detail_for(type, attrs), amount: amount_for(attrs),
                   by: user_names[list.last.whodunnit.to_s], at: list.last.created_at, brief: brief)
      end
    end
  end

  private

  # The record as it is now, or -- once deleted -- as it was just before, from
  # the destroy version's `object` column.
  def attributes_for(type, id, last_version)
    klass = type.safe_constantize
    record = klass.unscoped.find_by(id: id) if klass.respond_to?(:unscoped) && last_version.event != 'destroy'
    return record.attributes if record

    yaml = last_version.object.presence || last_version.object_changes
    data = YAML.safe_load(yaml.to_s, permitted_classes: YAML_CLASSES, aliases: true)
    return {} unless data.is_a?(Hash)

    # object_changes is { attr => [before, after] }; object is { attr => value }.
    last_version.object.present? ? data : data.transform_values { |pair| pair.is_a?(Array) ? pair.last : pair }
  rescue StandardError
    {}
  end

  # Invoices split by their own kind, so a sale and a purchase return don't
  # land in one "Sales & purchases" pile.
  def section_for(type, attrs)
    case type
    when 'PurchaseSaleDetail' then enum_label(PurchaseSaleDetail, :transaction_type, attrs['transaction_type'])&.pluralize || 'Invoices'
    when 'Sale', 'Purchase' then enum_label(type.constantize, :kind, attrs['kind'])&.pluralize || type.pluralize
    else EmailSchedule::ACTIVITY_TYPES.fetch(type, type.titleize.pluralize)
    end
  end

  def title_for(type, id, attrs)
    label = attrs['bill_no'].presence || attrs['name'].presence || attrs['title'].presence || attrs['code'].presence
    label ||= expense_types[attrs['expense_type_id']] if type == 'ExpenseEntry'
    label || "#{type.titleize} ##{id}"
  end

  def detail_for(type, attrs)
    parts = []
    parts << parties[attrs['sys_user_id']] if attrs['sys_user_id']
    parts << expense_types[attrs['expense_type_id']] if type == 'ExpenseEntry' && attrs['code'].present?
    parts << enum_label(SysUser, :user_group, attrs['user_group']) if type == 'SysUser'
    parts << attrs['comment'].to_s.truncate(60) if attrs['comment'].present? && parts.empty?
    parts.compact.join(' · ').presence
  end

  # Payment-style rows keep the money in debit/credit; their `amount` is a
  # running balance (millions, often negative), so it goes last there.
  def amount_for(attrs)
    columns = attrs.key?('debit') || attrs.key?('credit') ? %w[debit credit total_bill amount] : %w[total_bill amount]
    columns.each do |column|
      value = attrs[column].to_f
      return value if value.nonzero?
    end
    nil
  end

  # Enums come back as their label from a live record and as the integer from
  # YAML; either way, the label.
  def enum_label(klass, attr, value)
    return nil if value.nil?
    return value.to_s if value.is_a?(String) && !value.match?(/\A\d+\z/)

    klass.public_send(attr.to_s.pluralize).key(value.to_i)
  rescue StandardError
    nil
  end

  def change_brief
    @change_brief ||= ChangeBrief.new
  end

  def parties
    @parties || {}
  end

  def expense_types
    @expense_types || {}
  end

  def lookup(klass, column, ids)
    ids = ids.compact.uniq
    return {} if ids.empty?

    klass.unscoped.where(id: ids).pluck(:id, column).to_h
  rescue StandardError
    {}
  end

  # whodunnit is a User id (central database); blank for jobs and imports.
  def user_names
    @user_names ||= begin
      ids = @versions.map(&:whodunnit).compact.map(&:to_s).select { |id| id.match?(/\A\d+\z/) }.uniq
      ids.empty? ? {} : User.where(id: ids).pluck(:id, :name).to_h.transform_keys(&:to_s)
    end
  end
end
