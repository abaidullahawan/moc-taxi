# frozen_string_literal: true

module Api
  # The leads' activity log, as the CRM's lead page shows it, for an app that
  # keeps its own copy of the history. Callers log in via POST /api/auth/login
  # and send the token.
  #
  #   GET /api/activity                      every change, from the oldest
  #   GET /api/activity?updated_since=ISO    changes made at or after then
  #   GET /api/activity?cursor=...           the changes after the last page
  #
  # One entry per saved change to a lead, its contact details, a note or a
  # follow-up (PaperTrail's versions), oldest first:
  #
  #   { id:, lead_id:, record_type: "lead" | "contact" | "note" | "follow_up",
  #     record_id:, event: "create" | "update" | "destroy",
  #     changes: [{ field:, old:, new:, old_id:, new_id: }],
  #     user_id:, user_name:, at: }
  #
  # Fields use the lead feed's names (deal_status, client_number, size ...),
  # and old/new are names, not ids: a status change reads "New" → "Visit
  # done", with old_id/new_id alongside for the fields that are lookups.
  # Columns the app has no use for (codes, positions, internal timestamps) are
  # left out; a change with nothing else is skipped. "destroy" is archiving.
  # user is who made the change: a web user, an app user, or null for the
  # system (imports, automations).
  #
  # The cursor is opaque; keep passing the last next_cursor. Start once with
  # updated_since, then poll with the cursor: it reads only what came after.
  #
  # Who sees what: the admin tier every lead's history, anyone else the
  # history of the leads they hold now (ApiLeadAccess#lead_scope), archived
  # ones included.
  class ActivityApiController < ApplicationController
    include ApiTokenAuthenticatable
    include ApiLeadAccess
    api_token_auth only: %i[index]

    before_action :require_lead_access!

    DEFAULT_PER_PAGE = 100
    MAX_PER_PAGE = 500

    ITEM_TYPES = {
      'Lead' => 'lead', 'Contact' => 'contact', 'Note' => 'note', 'FollowUp' => 'follow_up'
    }.freeze

    # column => [API field, lookup model or nil]. Columns not listed are left out.
    FIELDS = {
      'Lead' => {
        'name' => ['name'], 'occupation' => ['client_number'], 'cnic' => ['cnic'], 'ntn' => ['size'],
        'nom_name' => ['extra_detail'],
        'lead_status_id' => ['deal_status', 'LeadStatus'], 'client_status_id' => ['client_status', 'ClientStatus'],
        'lead_project_id' => ['project_name', 'LeadProject'], 'lead_source_id' => ['source', 'LeadSource'],
        'deal_type_id' => ['deal_type', 'DealType'], 'assigned_to_id' => ['agent', 'User'],
        'deleted_at' => ['archived']
      },
      'Contact' => {
        'mobile' => ['mobile'], 'email' => ['email'], 'home' => ['home_phone'], 'office' => ['office_phone'],
        'address' => ['address'], 'comment' => ['comment'],
        'city_id' => ['city', 'City'], 'country_id' => ['country', 'Country']
      },
      'Note' => {
        'message' => ['message'], 'assigned_to_id' => ['assigned_to', 'User'], 'deleted_at' => ['deleted']
      },
      'FollowUp' => {
        'task_type_id' => ['task_type', 'TaskType'], 'priority' => ['priority'], 'date' => ['due_at'],
        'comment' => ['comment'], 'assigned_to_id' => ['assignee', 'User'], 'is_complete' => ['completed'],
        'deleted_at' => ['deleted']
      }
    }.freeze

    # The lead's cms_data keys the lead feed returns.
    CMS_FIELDS = %w[client_type category short_details].freeze

    # Which lead a version belongs to: [type column, id column] on the record.
    OWNER = {
      'Contact' => %w[contactable_type contactable_id],
      'Note' => %w[notable_type notable_id],
      'FollowUp' => %w[followable_type followable_id]
    }.freeze

    # GET /api/activity
    def index
      per_page = params[:per_page].to_i
      per_page = DEFAULT_PER_PAGE if per_page <= 0
      per_page = [per_page, MAX_PER_PAGE].min

      after_id = start_after_id
      return if performed?

      versions = PaperTrail::Version.where(item_type: ITEM_TYPES.keys).where('versions.id > ?', after_id)
                                    .order(:id).limit(per_page + 1).to_a
      has_more = versions.size > per_page
      versions = versions.first(per_page)
      next_cursor = versions.any? ? versions.last.id.to_s : params[:cursor].presence || after_id.to_s

      entries = versions.filter_map { |version| parse(version) }
      entries = visible(entries)
      names = lookup_names(entries)
      users = User.with_deleted.where(id: entries.filter_map { |e| e[:user_id] }.uniq).pluck(:id, :name).to_h

      render json: {
        activity: entries.map { |entry| entry_json(entry, names, users) },
        next_cursor: next_cursor,
        has_more: has_more
      }
    end

    private

    # The version id to read after: the cursor's, the last one before
    # updated_since, or 0 for everything. Renders a 400 on bad input.
    def start_after_id
      if params[:cursor].present?
        return params[:cursor].to_i if params[:cursor].to_s.match?(/\A\d+\z/)

        render json: { message: 'Invalid cursor.' }, status: :bad_request
      elsif params[:updated_since].present?
        since = parse_time(params[:updated_since])
        return render(json: { message: 'updated_since must be an ISO 8601 time.' }, status: :bad_request) unless since

        first = first_version_id_since(since)
        first ? first - 1 : PaperTrail::Version.maximum(:id).to_i
      else
        0
      end
    end

    # The first version made at or after since. versions has no index on
    # created_at, but ids grow with time, so a binary search over the primary
    # key finds it in a few dozen lookups instead of a scan.
    def first_version_id_since(since)
      lo = PaperTrail::Version.minimum(:id)
      hi = PaperTrail::Version.maximum(:id)
      return nil unless lo && hi

      at_or_after = lambda do |id|
        created = PaperTrail::Version.where('id >= ?', id).order(:id).pick(:created_at)
        created && created >= since
      end
      return nil unless at_or_after.call(hi)

      while lo < hi
        mid = (lo + hi) / 2
        if at_or_after.call(mid)
          hi = mid
        else
          lo = mid + 1
        end
      end
      PaperTrail::Version.where('id >= ?', lo).order(:id).pick(:id)
    end

    # { version:, lead_id:, changes: [[field, old, new, model]], user_id: }, or
    # nil for a version on something other than a lead, or with nothing to show.
    def parse(version)
      object = load_yaml(version.object)
      changes = load_yaml(version.object_changes)
      type = version.item_type

      lead_id = if type == 'Lead'
                  version.item_id
                else
                  type_col, id_col = OWNER.fetch(type)
                  owner_type = value_of(object, changes, type_col)
                  value_of(object, changes, id_col) if owner_type == 'Lead'
                end
      return nil unless lead_id

      fields = changed_fields(type, changes)
      # A contact is only ever destroyed along with its lead, whose own
      # "destroy" already says so.
      return nil if fields.empty? && (version.event == 'update' || type == 'Contact')

      { version: version, lead_id: lead_id.to_i, changes: fields, user_id: version.whodunnit.to_s[/\A\d+\z/]&.to_i }
    end

    # A column's value before the change, or after it for a create.
    def value_of(object, changes, column)
      object[column].presence || Array(changes[column]).last
    end

    def changed_fields(type, changes)
      fields = FIELDS.fetch(type).filter_map do |column, (field, model)|
        next unless changes.key?(column)

        before, after = Array(changes[column])
        next if before.blank? && after.blank?

        if %w[archived deleted].include?(field)
          [field, before.present?, after.present?, nil]
        else
          [field, before, after, model]
        end
      end
      fields + (type == 'Lead' ? cms_fields(changes['cms_data']) : [])
    end

    def cms_fields(change)
      before, after = Array(change).map { |h| h.is_a?(Hash) ? h : {} }
      return [] if before.nil? || after.nil?

      CMS_FIELDS.filter_map do |key|
        old = before[key].presence
        new = after[key].presence
        [key, old, new, nil] unless old == new
      end
    end

    def visible(entries)
      return entries if admin_tier?

      mine = lead_scope.with_deleted.where(id: entries.map { |e| e[:lead_id] }.uniq).pluck(:id).to_set
      entries.select { |e| mine.include?(e[:lead_id]) }
    end

    # { model => { id => name } } for every lookup id in these changes.
    def lookup_names(entries)
      ids = Hash.new { |h, k| h[k] = [] }
      entries.each do |entry|
        entry[:changes].each do |_, before, after, model|
          ids[model].push(before, after) if model
        end
      end
      ids.to_h do |model, list|
        list = list.compact.map(&:to_i).uniq
        klass = model.constantize
        klass = klass.with_deleted if klass.respond_to?(:with_deleted)
        column = model == 'User' ? :name : :title
        [model, klass.where(id: list).pluck(:id, column).to_h]
      end
    end

    def entry_json(entry, names, users)
      version = entry[:version]
      {
        id: version.id,
        lead_id: entry[:lead_id],
        record_type: ITEM_TYPES[version.item_type],
        record_id: version.item_id,
        event: version.event,
        changes: entry[:changes].map do |field, before, after, model|
          if model
            { field: field, old: names.dig(model, before.to_i), new: names.dig(model, after.to_i),
              old_id: before&.to_i, new_id: after&.to_i }
          else
            { field: field, old: plain(before), new: plain(after) }
          end
        end,
        user_id: entry[:user_id],
        user_name: users[entry[:user_id]],
        at: version.created_at&.iso8601
      }
    end

    def plain(value)
      value.respond_to?(:iso8601) ? value.in_time_zone.iso8601 : value
    end

    def load_yaml(raw)
      return {} if raw.blank?

      parsed = YAML.safe_load(raw, permitted_classes: LogsHelper::YAML_PERMITTED_CLASSES, aliases: true)
      parsed.is_a?(Hash) ? parsed : {}
    rescue Psych::Exception
      {}
    end

    def parse_time(raw)
      Time.zone.iso8601(raw.to_s)
    rescue ArgumentError
      nil
    end
  end
end
