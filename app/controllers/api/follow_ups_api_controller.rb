module Api
  # Lead follow-ups ("tasks" in the mobile app). Callers log in via
  # POST /api/auth/login and send the token.
  #
  #   GET    /api/follow-ups                     the Tasks list: open tasks, soonest first
  #   GET    /api/follow-ups?status=done         completed tasks, latest date first
  #   GET    /api/follow-ups?lead_id=4821        every task on one lead (status=all by default)
  #   GET    /api/follow-ups/:id                 one task
  #   POST   /api/follow-ups                     add a task to a lead
  #   PATCH  /api/follow-ups/:id                 edit fields, or { "done": true|false }
  #   DELETE /api/follow-ups/:id                 archive it (soft delete, restorable on the web)
  #   GET    /api/follow-ups/options             task types, priorities, agents, permissions
  #   GET    /api/follow-ups?updated_since= | ?cursor=   the sync feed: every task added,
  #                                              edited, done or archived on a lead the
  #                                              user can see, oldest change first
  #
  # Also under the paths the AAZ Group app asked for: GET /api/follow_ups,
  # POST /api/leads/:lead_id/follow_ups, PATCH /api/follow_ups/:id. Writes take
  # the names from that request as well: assignee_id (assigned_to_id),
  # completed (done), task_type by title (task_type_id). Adding a task takes
  # an Idempotency-Key (ApiIdempotency).
  #
  # Only follow-ups on leads: the web also files reminders on vouchers and
  # contracts, which the app has no screens for.
  #
  # Who sees what, as on the web:
  #   the list    -- tasks assigned to the user or anyone in their team
  #                  (User#visible_team_member_ids), like the Follow-ups page;
  #   one lead    -- all of that lead's tasks, like the lead page, for any lead
  #                  the user can see (ApiLeadAccess#lead_scope).
  # A task reachable either way can be opened, edited and archived.
  #
  # Permissions, as on the web:
  #   add, done/undo -- can?(:add, :all), the rule behind the lead page's buttons;
  #   edit, archive  -- the Follow-ups module is open to the user, the gate on
  #                     the Follow-ups page where editing and deleting live.
  #
  # "Today" and the overdue / upcoming split use the CRM's time zone.
  class FollowUpsApiController < ApplicationController
    include ApiTokenAuthenticatable
    include ApiLeadAccess
    include ApiIdempotency
    include ApiChangeFeed
    api_token_auth only: %i[index show create update destroy options]

    before_action :require_lead_access!
    before_action :accept_alias_names, only: %i[create update]
    idempotent only: %i[create]

    DEFAULT_PER_PAGE = 50
    MAX_PER_PAGE = 200
    STATUSES = %w[open done all].freeze
    WRITABLE = %w[task_type_id priority due_at comment assigned_to_id done].freeze

    # Raised by #apply_input! to turn a bad field into a 422.
    class InvalidField < StandardError
      attr_reader :payload

      def initialize(payload)
        @payload = payload
        super(payload[:message])
      end
    end

    # GET /api/follow-ups
    def index
      return feed if feed_requested?

      lead = nil
      if params[:lead_id].present?
        lead = lead_scope.find_by(id: params[:lead_id])
        return render json: { message: 'Lead not found.' }, status: :not_found unless lead
      end

      status = params[:status].presence || (lead ? 'all' : 'open')
      unless STATUSES.include?(status)
        return render json: { message: "status must be one of #{STATUSES.join(', ')}." }, status: :bad_request
      end

      base = lead ? lead_follow_ups(lead) : listed_follow_ups
      per_page = params[:per_page].to_i
      per_page = DEFAULT_PER_PAGE if per_page <= 0
      per_page = [per_page, MAX_PER_PAGE].min
      page = [params[:page].to_i, 1].max

      rows = with_status(base, status)
             .preload(:assigned_user, :user, :task_type, :followable)
             .offset((page - 1) * per_page)
             .limit(per_page + 1)
             .to_a
      has_more = rows.size > per_page
      rows = rows.first(per_page)
      @completed_at = completed_times(rows)

      render json: {
        follow_ups: rows.map { |f| follow_up_json(f) },
        page: page,
        has_more: has_more,
        counts: counts_for(base)
      }
    end

    # GET /api/follow-ups?updated_since=ISO | ?cursor=...
    # Tasks on every lead this user can see, or assigned to their team, with
    # archived ones (deleted: true) and those on archived leads, oldest change
    # first. Ticking done, editing and archiving all count as a change.
    def feed
      scope = FollowUp.with_deleted.where(followable_type: 'Lead')
      unless admin_tier?
        scope = scope.where(assigned_to_id: @current_api_user.visible_team_member_ids)
                     .or(scope.where(followable_id: lead_scope.with_deleted.select(:id)))
      end
      scope = scope.where(followable_id: params[:lead_id]) if params[:lead_id].present?
      rows, next_cursor, has_more = change_feed_page(scope.preload(:assigned_user, :user, :task_type, :followable),
                                                     table: 'follow_ups')
      return if performed?

      @completed_at = completed_times(rows)
      render json: { follow_ups: rows.map { |f| follow_up_json(f) }, next_cursor: next_cursor, has_more: has_more }
    end

    # GET /api/follow-ups/:id
    def show
      follow_up = find_follow_up
      return not_found unless follow_up

      render json: { follow_up: follow_up_json(follow_up) }
    end

    # POST /api/follow-ups
    #   { lead_id, task_type_id, priority, due_at, comment?, assigned_to_id? }
    #   task_type_id, priority and due_at are required, as on the web form.
    #   Assigned to the caller unless assigned_to_id names another agent.
    def create
      return forbidden('add tasks') unless can_add?

      if params[:lead_id].blank?
        return render json: { error: 'invalid', field: 'lead_id', message: 'lead_id is required.' },
                      status: :unprocessable_entity
      end
      lead = lead_scope.find_by(id: params[:lead_id])
      return render json: { message: 'Lead not found.' }, status: :not_found unless lead

      follow_up = FollowUp.new(followable: lead, reminder_type: 'leads',
                               created_by: @current_api_user.id, assigned_to_id: @current_api_user.id)
      apply_input!(follow_up)
      save_follow_up(follow_up, :created)
    rescue InvalidField => e
      render json: e.payload, status: :unprocessable_entity
    end

    # PATCH /api/follow-ups/:id
    #   Any of task_type_id, priority, due_at, comment, assigned_to_id, done.
    #   done alone needs the add permission (the web checkbox); any other field
    #   needs edit. Required fields can't be cleared.
    def update
      follow_up = find_follow_up
      return not_found unless follow_up

      sent = WRITABLE.select { |k| params.key?(k) }
      if sent.empty?
        return render json: { error: 'nothing_to_update', message: "Send at least one of #{WRITABLE.join(', ')}." },
                      status: :unprocessable_entity
      end
      return forbidden('mark tasks done') if sent.include?('done') && !can_add?
      return forbidden('edit tasks') if (sent - ['done']).any? && !can_edit?

      apply_input!(follow_up)
      save_follow_up(follow_up, :ok)
    rescue InvalidField => e
      render json: e.payload, status: :unprocessable_entity
    end

    # DELETE /api/follow-ups/:id
    # Archives the task, as the web Delete does. Repeating the call succeeds.
    def destroy
      return forbidden('archive tasks') unless can_edit?

      follow_up = find_follow_up(with_deleted: true)
      return not_found unless follow_up

      PaperTrail.request.whodunnit = @current_api_user.id
      follow_up.destroy! unless follow_up.deleted?
      render json: { follow_up: follow_up_json(FollowUp.with_deleted.find(follow_up.id)), message: 'Task archived.' }
    end

    # GET /api/follow-ups/options
    def options
      render json: {
        task_types: TaskType.order(:id).pluck(:id, :title).map { |id, title| { id: id, title: title } },
        priorities: FollowUp.priorities.map { |value, label| { value: value, label: label } },
        agents: assignable_users.order(:name).pluck(:id, :name).map { |id, name| { id: id, name: name } },
        permissions: { add: can_add?, edit: can_edit?, archive: can_edit? }
      }
    end

    private

    # --- Scopes -------------------------------------------------------------

    # Lead follow-ups whose lead still exists (Lead's default scope hides
    # archived leads, so their tasks drop out with them).
    def lead_follow_ups_base(with_deleted: false)
      model = with_deleted ? FollowUp.with_deleted : FollowUp
      model.where(followable_type: 'Lead', followable_id: Lead.select(:id))
    end

    # The Tasks list: the web Follow-ups page's rule.
    def listed_follow_ups
      lead_follow_ups_base.where(assigned_to_id: @current_api_user.visible_team_member_ids)
    end

    def lead_follow_ups(lead)
      lead_follow_ups_base.where(followable_id: lead.id)
    end

    # Anything the user could reach from the list or from a lead they can see.
    def find_follow_up(with_deleted: false)
      base = lead_follow_ups_base(with_deleted: with_deleted)
      base.where(assigned_to_id: @current_api_user.visible_team_member_ids)
          .or(base.where(followable_id: lead_scope.select(:id)))
          .preload(:assigned_user, :user, :task_type, :followable)
          .find_by(id: params[:id])
    end

    def open_scope(scope)
      scope.where(is_complete: [false, nil])
    end

    # Open: soonest first, overdue at the top, undated last.
    # Done / all: latest date first, as the web lists them.
    def with_status(scope, status)
      case status
      when 'open'
        open_scope(scope).order(Arel.sql('follow_ups.date IS NULL, follow_ups.date ASC, follow_ups.id ASC'))
      when 'done'
        scope.where(is_complete: true).order(date: :desc, id: :desc)
      else
        scope.order(date: :desc, id: :desc)
      end
    end

    # Same buckets as the web Follow-ups tabs (Overdue / Today / Future / Complete),
    # plus open: every task not done, undated ones included.
    def counts_for(scope)
      open = open_scope(scope)
      today = Time.zone.today
      {
        open: open.count,
        overdue: open.where('follow_ups.date < ?', today.beginning_of_day).count,
        today: open.where(date: today.all_day).count,
        upcoming: open.where('follow_ups.date > ?', today.end_of_day).count,
        done: scope.where(is_complete: true).count
      }
    end

    # Who a task may be assigned to: the web lead page's agent list.
    def assignable_users
      User.where(id: @current_api_user.company_member_ids | @current_api_user.visible_team_member_ids)
    end

    # --- Permissions ----------------------------------------------------------

    def can_add?
      @can_add = Ability.new(@current_api_user).can?(:add, :all) if @can_add.nil?
      @can_add
    end

    # The latest Follow-ups permission row, as ApplicationController#module_permission_for picks it.
    def can_edit?
      return @can_edit unless @can_edit.nil?

      perm = @current_api_user.user_permissions.order(updated_at: :desc, id: :desc).find_by(module: 'follow_ups')
      @can_edit = perm.present? && !perm.is_hidden && perm.can_accessed == true
    end

    def forbidden(action)
      render json: { error: 'not_permitted', message: "This account is not allowed to #{action}." },
             status: :forbidden
    end

    def not_found
      render json: { message: 'Task not found.' }, status: :not_found
    end

    # --- Writes ---------------------------------------------------------------

    # The names the AAZ Group app's request uses, read as ours when ours were
    # not sent.
    def accept_alias_names
      params['done'] = params['completed'] if params.key?('completed') && !params.key?('done')
      params['assigned_to_id'] = params['assignee_id'] if params.key?('assignee_id') && !params.key?('assigned_to_id')
      return unless params.key?('task_type') && !params.key?('task_type_id')

      title = params['task_type'].to_s.strip.downcase
      params['task_type_id'] = title.present? ? TaskType.where('LOWER(TRIM(title)) = ?', title).pick(:id).to_s : ''
    end

    # Copies the sent fields onto the follow-up; raises InvalidField.
    def apply_input!(follow_up)
      if params.key?('task_type_id')
        task_type = TaskType.find_by(id: params['task_type_id'].to_s.strip.presence)
        invalid!('task_type_id', 'Choose a task type.', TaskType.order(:id).pluck(:title)) unless task_type
        follow_up.task_type_id = task_type.id
      end

      if params.key?('priority')
        raw = params['priority'].to_s.strip.downcase
        value = FollowUp.priorities.find { |key, label| key == raw || label.downcase == raw }&.first
        invalid!('priority', 'Choose a priority.', FollowUp.priorities.values) unless value
        follow_up.priority = value
      end

      if params.key?('due_at')
        due = parse_time(params['due_at'])
        invalid!('due_at', 'Pick a date and time (ISO 8601, e.g. 2026-11-10T15:30:00+05:00).') unless due
        follow_up.date = due
      end

      follow_up.comment = params['comment'].to_s.strip.presence if params.key?('comment')

      if params.key?('assigned_to_id')
        raw = params['assigned_to_id'].to_s.strip
        unless raw.present? && assignable_users.exists?(id: raw)
          invalid!('assigned_to_id', 'Choose an agent from the list. See agents in /api/follow-ups/options.')
        end
        follow_up.assigned_to_id = raw.to_i
      end

      follow_up.is_complete = ActiveModel::Type::Boolean.new.cast(params['done']) == true if params.key?('done')

      # The web form's required fields (LeadsController#activity_errors).
      invalid!('task_type_id', 'Choose a task type.') if follow_up.task_type_id.blank?
      invalid!('priority', 'Choose a priority.') if follow_up.priority.blank?
      invalid!('due_at', 'Pick a date and time.') if follow_up.date.blank?
    end

    def invalid!(field, message, allowed = nil)
      payload = { error: 'invalid', field: field, message: message }
      payload[:allowed] = allowed if allowed
      raise InvalidField, payload
    end

    def save_follow_up(follow_up, status)
      # So the task's history names the app user, as it would for a web edit.
      PaperTrail.request.whodunnit = @current_api_user.id
      if follow_up.save
        render json: { follow_up: follow_up_json(follow_up.reload) }, status: status
      else
        msgs = follow_up.errors.full_messages
        render json: { error: 'invalid', message: msgs.to_sentence, errors: msgs }, status: :unprocessable_entity
      end
    end

    def parse_time(raw)
      Time.zone.iso8601(raw.to_s)
    rescue ArgumentError
      nil
    end

    # --- JSON -----------------------------------------------------------------

    # When each done task was ticked done: its last version that set
    # is_complete to true (there is no column for it). Nil for an open task,
    # and for one done before its history was kept.
    def completed_times(rows)
      ids = rows.select { |f| f.is_complete == true }.map(&:id)
      return {} if ids.empty?

      PaperTrail::Version.where(item_type: 'FollowUp', item_id: ids, event: %w[create update])
                         .where("object_changes LIKE '%is_complete%'")
                         .order(:id).each_with_object(ids.index_with(nil)) do |version, times|
        changes = YAML.safe_load(version.object_changes.to_s, permitted_classes: LogsHelper::YAML_PERMITTED_CLASSES,
                                                              aliases: true)
        after = Array(changes.is_a?(Hash) ? changes['is_complete'] : nil)[1]
        times[version.item_id] = version.created_at if [true, 1, '1', 't', 'true'].include?(after)
      rescue Psych::Exception
        next
      end
    end

    def completed_at_of(follow_up)
      return nil unless follow_up.is_complete == true

      @completed_at ||= {}
      @completed_at[follow_up.id] = completed_times([follow_up])[follow_up.id] unless @completed_at.key?(follow_up.id)
      @completed_at[follow_up.id]
    end

    # task_type: older rows keep a free-text title in the task_type column,
    # which the association of the same name hides (hence f[:task_type]).
    def follow_up_json(f)
      lead = f.followable
      {
        id: f.id,
        lead_id: f.followable_id,
        lead_name: lead&.name,
        lead_code: lead&.code,
        task_type_id: f.task_type_id,
        task_type: f.task_type&.title || f[:task_type].presence,
        priority: f.priority,
        priority_label: f.priority && FollowUp.priorities[f.priority],
        due_at: f.date&.iso8601,
        comment: f.comment.presence,
        assigned_to_id: f.assigned_to_id,
        assigned_to_name: f.assigned_user&.name,
        created_by_id: f.created_by,
        created_by_name: f.user&.name,
        done: f.is_complete == true,
        completed_at: completed_at_of(f)&.iso8601,
        created_at: f.created_at&.iso8601,
        updated_at: f.updated_at&.iso8601,
        deleted: f.deleted_at.present?
      }
    end
  end
end
