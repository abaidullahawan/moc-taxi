module Api
  # Lead feed for external apps (first consumer: Abdul-Rehman's sales app).
  # Callers log in via POST /api/auth/login and send the token.
  #
  #   GET   /api/leads                    full list, oldest change first
  #   GET   /api/leads?updated_since=ISO  only leads changed since then
  #   GET   /api/leads?cursor=...         the next page; keep polling with the
  #                                       last next_cursor to receive changes
  #   GET    /api/leads/:id               one lead (also the "edit" read)
  #   POST   /api/leads                   create a lead
  #   PATCH  /api/leads/:id               edit any of its fields
  #   DELETE /api/leads/:id               archive it (soft delete)
  #   PATCH  /api/leads/:id/agent         transfer it to another agent (agent_id)
  #   GET    /api/leads/options           current titles for every value list
  #   GET    /api/leads/counts            totals by deal status and by agent
  #
  # Writes take the same field names the feed returns (see lead_json), so an
  # app can read a lead, change fields and send them back. Lookups (statuses,
  # project, source, deal type, city, country) take a title from
  # /api/leads/options, or the matching *_id.
  #
  # Archived (soft-deleted) leads stay in the feed with deleted: true so the
  # app can drop them. A lead counts as changed when the lead row or its
  # contact row is saved. For an agent, a lead moved to someone else stays in
  # their feed too, as { id, removed: true, reason: "reassigned", ... } with
  # none of its details, so the app can drop it (see #removed_lead_json).
  #
  # Creates take an Idempotency-Key (ApiIdempotency).
  class LeadsApiController < ApplicationController
    include ApiTokenAuthenticatable
    include ApiLeadAccess
    include ApiIdempotency
    api_token_auth only: %i[index show create update destroy options transfer counts]

    # Writable without the update permission, as on the web lead page
    # (update_deal_status / update_client_status): open to anyone who can see
    # the lead. Mind the swapped names: "deal status" is lead_status_id.
    STATUS_FIELDS = %w[deal_status client_status].freeze

    # field => [column, model, id param]. Can't be cleared: older leads keep a
    # free-text copy of status/project/source in cms_data, which lead_json
    # falls back to, so a cleared lookup would still read back as the old
    # value here while the web shows it blank.
    LOOKUP_FIELDS = {
      'deal_status' => [:lead_status_id, 'LeadStatus', 'deal_status_id'],
      'client_status' => [:client_status_id, 'ClientStatus', 'client_status_id'],
      'project_name' => [:lead_project_id, 'LeadProject', 'project_id'],
      'source' => [:lead_source_id, 'LeadSource', 'source_id'],
      'deal_type' => [:deal_type_id, 'DealType', 'deal_type_id']
    }.freeze

    # API name => leads column.
    LEAD_FIELDS = {
      'name' => :name, 'code' => :code, 'client_number' => :occupation,
      'cnic' => :cnic, 'size' => :ntn, 'extra_detail' => :nom_name
    }.freeze

    # API name => contacts column.
    CONTACT_FIELDS = {
      'mobile' => :mobile, 'email' => :email, 'home_phone' => :home,
      'office_phone' => :office, 'address' => :address, 'comment' => :comment
    }.freeze

    # field => [contacts column, model, id param]; these can be cleared.
    CONTACT_LOOKUPS = {
      'city' => [:city_id, 'City', 'city_id'],
      'country' => [:country_id, 'Country', 'country_id']
    }.freeze

    # Kept in cms_data, which has no columns of its own for them.
    CMS_FIELDS = %w[client_type category short_details].freeze

    # Raised by #apply_input! to turn a bad field into a 422.
    class InvalidField < StandardError
      attr_reader :payload

      def initialize(payload)
        @payload = payload
        super(payload[:message])
      end
    end

    before_action :require_lead_access!
    idempotent only: %i[create]

    DEFAULT_PER_PAGE = 100
    MAX_PER_PAGE = 500

    # Contacts are saved on their own row when only a phone or address is
    # edited, so a lead's change time is the later of the two. One contact per
    # lead is the rule, but MAX() keeps a stray duplicate from repeating a lead.
    CONTACTS_JOIN = <<~SQL.squish
      LEFT JOIN (
        SELECT contactable_id, MAX(updated_at) AS updated_at
        FROM contacts WHERE contactable_type = 'Lead'
        GROUP BY contactable_id
      ) lead_contacts ON lead_contacts.contactable_id = leads.id
    SQL
    # The same, for the given leads only (see #changed_lead_ids).
    CONTACTS_JOIN_FOR_IDS = <<~SQL.squish
      LEFT JOIN (
        SELECT contactable_id, MAX(updated_at) AS updated_at
        FROM contacts WHERE contactable_type = 'Lead' AND contactable_id IN (?)
        GROUP BY contactable_id
      ) lead_contacts ON lead_contacts.contactable_id = leads.id
    SQL
    CHANGED_AT = 'GREATEST(leads.updated_at, COALESCE(lead_contacts.updated_at, leads.updated_at))'.freeze
    CURSOR_FORMAT = /\A\d{4}-\d{2}-\d{2} \d{2}:\d{2}:\d{2}\.\d{6}\|\d+\z/
    # A poll whose cursor has at most this many changed leads after it reads
    # only those; one further back (a first sync paging through every lead)
    # reads them all.
    CHANGED_IDS_MAX = 2_000

    # GET /api/leads
    def index
      per_page = params[:per_page].to_i
      per_page = DEFAULT_PER_PAGE if per_page <= 0
      per_page = [per_page, MAX_PER_PAGE].min

      if params[:cursor].present?
        changed_at, last_id = decode_cursor(params[:cursor])
        return render json: { message: 'Invalid cursor.' }, status: :bad_request unless changed_at

        since = changed_at
      elsif params[:updated_since].present?
        since = parse_time(params[:updated_since])
        return render json: { message: 'updated_since must be an ISO 8601 time.' }, status: :bad_request unless since
      end

      ids = changed_lead_ids(since) if since
      scope = feed_scope
                        .joins(ids ? ApplicationRecord.sanitize_sql_array([CONTACTS_JOIN_FOR_IDS, ids.presence || [0]]) : CONTACTS_JOIN)
                        .select("leads.*, DATE_FORMAT(#{CHANGED_AT}, '%Y-%m-%d %H:%i:%s.%f') AS sync_key")
      scope = scope.where(id: ids) if ids

      if params[:cursor].present?
        # The cursor is the DB's own string, so no timezone conversion can
        # shift it and skip or repeat a row.
        scope = scope.where("#{CHANGED_AT} > :t OR (#{CHANGED_AT} = :t AND leads.id > :id)", t: changed_at, id: last_id)
      elsif since
        scope = scope.where("#{CHANGED_AT} >= ?", since)
      end

      rows = scope.order(Arel.sql("#{CHANGED_AT} ASC, leads.id ASC"))
                  .limit(per_page + 1)
                  .preload(:lead_status, :client_status, :lead_source, :lead_project, :deal_type,
                           :assigned_user, contact: %i[city country])
                  .to_a
      has_more = rows.size > per_page
      rows = rows.first(per_page)

      next_cursor = rows.any? ? encode_cursor(rows.last) : params[:cursor].presence
      preload_assignments(rows.map(&:id))

      render json: {
        leads: rows.map { |lead| lead.assigned_to_id == @current_api_user.id || admin_tier? ? lead_json(lead) : removed_lead_json(lead) },
        next_cursor: next_cursor,
        has_more: has_more
      }
    end

    # GET /api/leads/:id
    def show
      lead = lead_scope.with_deleted
                       .preload(:lead_status, :client_status, :lead_source, :lead_project, :deal_type,
                                :assigned_user, contact: %i[city country])
                       .find_by(id: params[:id])
      return render json: { message: 'Lead not found.' }, status: :not_found unless lead

      render json: { lead: lead_json(lead) }
    end

    # POST /api/leads
    #   name is required; every other field is optional. code is generated
    #   when not sent. Staff and salesmen can only create leads assigned to
    #   themselves (they could not see any other), so agent_id is ignored for
    #   them. Needs the Leads "create" permission.
    #
    #   Duplicates: the response's existing_leads lists other live leads with
    #   the same mobile (last 10 digits) or email, so the app can warn. The
    #   same create resent by the same user within 10 minutes (same name and
    #   mobile/email) makes no second lead: it answers 200 with the lead
    #   already saved and already_saved: true.
    def create
      return forbidden('create') unless permitted?(:can_create)

      lead = Lead.new
      lead.build_contact
      apply_input!(lead, creating: true)
      lead.code = unique_lead_code(lead.name) if lead.code.blank?
      lead.assigned_to_id = @current_api_user.id unless admin_tier?
      lead.assignment_source = 'api' # a pool's pick on save still records itself as 'pool'

      existing = LeadDuplicates.existing(mobile: lead.contact&.mobile, email: lead.contact&.email,
                                         visible_ids: lead_scope)
      # The same create sent again (a retry on a slow connection, Save tapped
      # twice): answer with the lead already made instead of a second one.
      if (saved = resubmitted_lead(lead, existing))
        return render json: { lead: lead_json(saved), already_saved: true, duplicate: false, existing_leads: [] },
                      status: :ok
      end

      # Other leads with this mobile/email are reported, not refused, so the
      # app can warn; the web form makes the user confirm instead. duplicate:
      # true when there is at least one.
      save_lead(lead, :created, duplicate: existing.any?, existing_leads: existing.map { |e| existing_lead_json(e) })
    rescue InvalidField => e
      render json: e.payload, status: :unprocessable_entity
    end

    # PATCH /api/leads/:id
    # Only the fields sent are touched; send null or "" to clear a plain field.
    # Changing only deal_status / client_status works for anyone who can see
    # the lead; any other field needs the Leads "update" permission. Only the
    # admin tier can reassign (agent_id). Returns the updated lead.
    def update
      lead = lead_scope.find_by(id: params[:id])
      return render json: { message: 'Lead not found.' }, status: :not_found unless lead

      sent = writable_keys_sent
      if sent.empty?
        return render json: { error: 'nothing_to_update', message: 'Send at least one lead field to change.' },
                      status: :unprocessable_entity
      end
      return forbidden('update') unless (sent - STATUS_FIELDS).empty? || permitted?(:can_update)

      apply_input!(lead, creating: false)
      save_lead(lead, :ok)
    rescue InvalidField => e
      render json: e.payload, status: :unprocessable_entity
    end

    # DELETE /api/leads/:id
    # Archives the lead, as the web Delete does: it stays in the feed with
    # deleted: true and can be restored on the web. Repeating the call on an
    # archived lead succeeds. Needs the Leads "delete" permission.
    def destroy
      return forbidden('delete') unless permitted?(:can_delete)

      lead = lead_scope.with_deleted.find_by(id: params[:id])
      return render json: { message: 'Lead not found.' }, status: :not_found unless lead

      PaperTrail.request.whodunnit = @current_api_user.id
      lead.destroy! unless lead.deleted?
      render json: { lead: lead_json(Lead.with_deleted.find(lead.id)), message: 'Lead archived.' }
    end

    # PATCH /api/leads/:id/agent  { "agent_id": 911 }
    # Transfers the lead to another agent of the company (null or "" leaves it
    # unassigned), as the CRM's Assign does: the new agent is notified and the
    # hand-off is recorded (assigned_by "api"). Admin tier with the Leads
    # "update" permission only, as for agent_id on PATCH /api/leads/:id.
    def transfer
      lead = lead_scope.find_by(id: params[:id])
      return render json: { message: 'Lead not found.' }, status: :not_found unless lead
      return forbidden('reassign') unless admin_tier?
      return forbidden('update') unless permitted?(:can_update)
      unless params.key?('agent_id')
        return render json: { error: 'invalid', field: 'agent_id', message: 'agent_id is required.' },
                      status: :unprocessable_entity
      end

      apply_agent!(lead)
      save_lead(lead, :ok)
    rescue InvalidField => e
      render json: e.payload, status: :unprocessable_entity
    end

    # GET /api/leads/counts
    # Live (not archived) leads this user can see, in total, by deal status
    # and by agent, for a daily check that both systems hold the same leads.
    # A null id is leads with no deal status / no agent.
    def counts
      scope = lead_scope
      by_status = scope.group(:lead_status_id).count
      by_agent = scope.group(:assigned_to_id).count
      statuses = LeadStatus.where(id: by_status.keys.compact).pluck(:id, :title).to_h
      agents = User.with_deleted.where(id: by_agent.keys.compact).pluck(:id, :name).to_h

      render json: {
        total: by_status.values.sum,
        by_deal_status: by_status.sort_by { |id, _| [id.nil? ? 1 : 0, id.to_i] }.map do |id, count|
          { deal_status_id: id, deal_status: statuses[id], count: count }
        end,
        by_agent: by_agent.sort_by { |id, _| [id.nil? ? 1 : 0, id.to_i] }.map do |id, count|
          { agent_id: id, agent_name: agents[id], count: count }
        end,
        counted_at: Time.current.iso8601
      }
    end

    # GET /api/leads/options
    #   permissions: what this user may do, so the app can hide buttons.
    #   agents:      who agent_id may be set to (admin tier only; empty
    #                otherwise, as their leads are always their own).
    def options
      perm = lead_permission
      render json: {
        project_name: LeadProject.order(:id).pluck(:title),
        deal_status: LeadStatus.order(:id).pluck(:title),
        client_status: ClientStatus.order(:id).pluck(:title),
        source: LeadSource.order(:id).pluck(:title),
        deal_type: DealType.order(:id).pluck(:title),
        city: City.order(:title).pluck(:title),
        country: Country.order(:title).pluck(:title),
        agents: admin_tier? ? company_users.order(:name).pluck(:id, :name).map { |id, name| { id: id, name: name } } : [],
        permissions: {
          create: perm&.can_create == true,
          update: perm&.can_update == true,
          delete: perm&.can_delete == true,
          reassign: admin_tier?
        }
      }
    end

    private

    # The user's Leads row in Settings > Permissions, as the web's
    # check_can_create / check_can_update / check_can_delete read it. A user
    # with no row is refused rather than 500ing like the web does.
    def lead_permission
      return @lead_permission if defined?(@lead_permission)

      @lead_permission = @current_api_user.user_permissions.find_by(module: 'leads')
    end

    def permitted?(flag)
      lead_permission&.public_send(flag) == true
    end

    def forbidden(action)
      render json: { error: 'not_permitted', message: "This account is not allowed to #{action} leads." },
             status: :forbidden
    end

    # Users of the token's company: the only ones a lead may be assigned to.
    def company_users
      User.where(company_type: @api_company)
    end

    def writable_keys_sent
      keys = LEAD_FIELDS.keys + CONTACT_FIELDS.keys + CMS_FIELDS + ['agent_id']
      keys += LOOKUP_FIELDS.flat_map { |field, (_, _, id_param)| [field, id_param] }
      keys += CONTACT_LOOKUPS.flat_map { |field, (_, _, id_param)| [field, id_param] }
      sent = keys.select { |k| params.key?(k) }
      # Report a lookup by its field name whichever spelling was used, so a
      # status sent as deal_status_id still counts as a status-only edit.
      sent.map { |k| LOOKUP_FIELDS.find { |_, (_, _, id_param)| id_param == k }&.first || k }.uniq
    end

    # Copies the sent fields onto the lead and its contact; raises InvalidField.
    def apply_input!(lead, creating:)
      LEAD_FIELDS.each do |field, column|
        lead[column] = params[field].to_s.strip.presence if params.key?(field)
      end
      if creating && lead.name.blank?
        raise InvalidField.new(error: 'invalid', field: 'name', message: 'name is required.')
      end

      LOOKUP_FIELDS.each do |field, (column, model, id_param)|
        record = lookup(field, model, id_param, clearable: false)
        lead[column] = record.id if record
      end

      # Built only when a contact field is sent, so a status-only edit of a
      # lead without a contact doesn't save an empty one.
      contact_keys = CONTACT_FIELDS.keys + CONTACT_LOOKUPS.flat_map { |f, (_, _, id_param)| [f, id_param] }
      if contact_keys.any? { |k| params.key?(k) }
        contact = lead.contact || lead.build_contact
        CONTACT_FIELDS.each do |field, column|
          contact[column] = params[field].to_s.strip.presence if params.key?(field)
        end
        CONTACT_LOOKUPS.each do |field, (column, model, id_param)|
          next unless params.key?(field) || params.key?(id_param)

          contact[column] = lookup(field, model, id_param, clearable: true)&.id
        end
      end

      cms_changes = CMS_FIELDS.select { |f| params.key?(f) }.to_h { |f| [f, params[f].to_s.strip.presence] }
      if cms_changes.any?
        cms = lead.cms_data.is_a?(Hash) ? lead.cms_data : {}
        lead.cms_data = cms.merge(cms_changes).compact
      end

      apply_agent!(lead) if params.key?('agent_id')
    end

    # Returns the record named by `field` (title) or `id_param` (id), nil when
    # neither was sent or a clearable one was sent blank.
    def lookup(field, model_name, id_param, clearable:)
      by_id = params.key?(id_param)
      return nil unless by_id || params.key?(field)

      raw = params[by_id ? id_param : field].to_s.strip
      model = model_name.constantize
      return nil if raw.empty? && clearable

      record = if raw.empty? then nil
               elsif by_id then model.find_by(id: raw)
               else model.find_by('LOWER(TRIM(title)) = ?', raw.downcase)
               end
      return record if record

      raise InvalidField.new(
        error: 'invalid_value',
        field: field,
        message: raw.empty? ? "#{field} can't be cleared." : "Unknown #{field.tr('_', ' ')} \"#{raw}\".",
        allowed: model.order(:id).pluck(:title)
      )
    end

    # Staff and salesmen can't reassign: a lead given away would vanish from
    # their own scope. On create, #create assigns it to them regardless.
    def apply_agent!(lead)
      return unless admin_tier?

      raw = params['agent_id'].to_s.strip
      lead.assignment_source = 'api'
      if raw.empty?
        lead.assigned_to_id = nil
      elsif company_users.exists?(id: raw)
        lead.assigned_to_id = raw.to_i
      else
        raise InvalidField.new(error: 'invalid_value', field: 'agent_id',
                               message: "agent_id #{raw} is not a user of this company. See agents in /api/leads/options.")
      end
    end

    # A create repeated by the same user within this window, with the same name
    # and mobile/email, is the same lead (see #create).
    RESUBMIT_WINDOW = 10.minutes

    def resubmitted_lead(lead, existing)
      name = lead.name.to_s.squish.downcase
      recent = existing.select do |e|
        e.created_at && e.created_at > RESUBMIT_WINDOW.ago && e.name.to_s.squish.downcase == name
      end
      return if name.blank? || recent.empty?

      mine = PaperTrail::Version.where(item_type: 'Lead', item_id: recent.map(&:id), event: 'create',
                                       whodunnit: @current_api_user.id.to_s).pluck(:item_id)
      id = recent.map(&:id).find { |i| mine.include?(i) }
      id && Lead.preload(:lead_status, :client_status, :lead_source, :lead_project, :deal_type,
                         :assigned_user, contact: %i[city country]).find_by(id: id)
    end

    # visible: this user can open it with GET /api/leads/:id.
    def existing_lead_json(entry)
      { id: entry.id, name: entry.name, agent_id: entry.agent_id, agent_name: entry.agent,
        received_at: entry.created_at&.iso8601, visible: entry.visible }
    end

    def save_lead(lead, status, extra = {})
      # So the lead's history names the app user, as it would for a web edit.
      PaperTrail.request.whodunnit = @current_api_user.id
      if lead.save
        render json: { lead: lead_json(lead.reload) }.merge(extra), status: status
      else
        render json: { error: 'invalid', message: lead_errors(lead).to_sentence, errors: lead_errors(lead) },
               status: :unprocessable_entity
      end
    rescue ActiveRecord::InvalidForeignKey
      render json: { error: 'invalid', message: 'A related record (status, project, source, deal type or agent) no longer exists.' },
             status: :unprocessable_entity
    end

    def lead_errors(lead)
      msgs = lead.errors.full_messages
      msgs += lead.contact.errors.full_messages.map { |m| "Contact #{m}" } if lead.contact&.errors&.any?
      msgs.uniq
    end

    # Same scheme as the web form and lead intake.
    def unique_lead_code(name)
      Lead.generate_code(name)
    end

    # admin_tier?, lead_scope and require_lead_access! come from ApiLeadAccess.

    # Field names follow the "Lead fields we need" table of the integration
    # request. Lookup titles win over the free-text cms_data copies, which only
    # older or API-created leads carry. Mind the swapped names: "Deal status"
    # is lead_status_id and "Client status" is client_status_id.
    def lead_json(lead)
      cms = lead.cms_data.is_a?(Hash) ? lead.cms_data : {}
      contact = lead.contact

      {
        id: lead.id,
        code: lead.code,
        name: lead.name,
        client_number: lead.occupation.presence,
        cnic: lead.cnic.presence,
        mobile: contact&.mobile.presence,
        email: contact&.email.presence,
        home_phone: contact&.home.presence,
        office_phone: contact&.office.presence,
        project_name: lead.lead_project&.title || cms['project_name'].presence,
        project_id: lead.lead_project_id,
        client_type: cms['client_type'].presence,
        client_status: lead.client_status&.title || cms['client_status'].presence,
        client_status_id: lead.client_status_id,
        category: cms['category'].presence,
        deal_status: lead.lead_status&.title || cms['deal_status'].presence,
        deal_status_id: lead.lead_status_id,
        deal_type: lead.deal_type&.title,
        deal_type_id: lead.deal_type_id,
        source: lead.lead_source&.title || cms['source'].presence,
        source_id: lead.lead_source_id,
        size: lead.ntn.presence,
        extra_detail: lead.nom_name.presence,
        short_details: cms['short_details'].presence,
        agent_id: lead.assigned_to_id,
        agent_name: lead.assigned_user&.name,
        **assignment_json(lead),
        address: contact&.address.presence,
        city: contact&.city&.title,
        city_id: contact&.city_id,
        country: contact&.country&.title,
        country_id: contact&.country_id,
        comment: contact&.comment.presence,
        received_at: lead.created_at&.iso8601,
        updated_at: lead.updated_at&.iso8601,
        deleted: lead.deleted_at.present?,
        deleted_at: lead.deleted_at&.iso8601
      }
    end

    # The feed's leads: the user's lead_scope, archived ones included, plus for
    # an agent every lead they once held (LeadAssignment), so one moved to
    # someone else still comes through, as removed_lead_json.
    def feed_scope
      return lead_scope.with_deleted if admin_tier? || !LeadAssignment.available?

      Lead.with_deleted.where(
        'leads.assigned_to_id = :me OR leads.id IN (SELECT lead_id FROM lead_assignments WHERE user_id = :me)',
        me: @current_api_user.id
      )
    end

    # A lead the agent no longer holds: enough for the app to drop it.
    def removed_lead_json(lead)
      {
        id: lead.id,
        removed: true,
        reason: lead.deleted_at.present? ? 'archived' : 'reassigned',
        agent_id: lead.assigned_to_id,
        agent_name: lead.assigned_user&.name,
        updated_at: lead.updated_at&.iso8601,
        deleted: lead.deleted_at.present?
      }
    end

    # Each lead's latest hand-off (LeadAssignment), for assignment_json.
    def preload_assignments(lead_ids)
      @assignments ||= {}
      missing = lead_ids - @assignments.keys
      return @assignments if missing.empty?

      found = if LeadAssignment.available?
                latest = LeadAssignment.where(lead_id: missing).group(:lead_id).maximum(:id).values
                LeadAssignment.where(id: latest).preload(:assigned_by).index_by(&:lead_id)
              else
                {}
              end
      missing.each { |id| @assignments[id] = found[id] }
      @assignments
    end

    # assigned_at: when the current agent got the lead. assigned_by: how --
    #   manual (someone on the web), pool (a pool's pick), auto_reassign (lead
    #   routing moved it on), automation (a Lead Automation or lead intake),
    #   api (this API); null when not recorded (leads assigned before
    #   hand-offs were tracked). assigned_by_id/_name: the person, if any.
    def assignment_json(lead)
      row = preload_assignments([lead.id])[lead.id]
      row = nil unless row && lead.assigned_to_id.present? && row.user_id == lead.assigned_to_id
      {
        assigned_at: (lead.assigned_at || row&.assigned_at)&.iso8601,
        assigned_by: row&.source,
        assigned_by_id: row&.assigned_by_id,
        assigned_by_name: row&.assigned_by&.name
      }
    end

    # The leads whose row or contact was saved at or after since: every lead
    # whose change time (CHANGED_AT) can be since or later. Through the
    # updated_at indexes, so a poll with nothing new reads two index ranges
    # instead of every lead and contact (the app polls once a minute, day and
    # night). nil when there are more than CHANGED_IDS_MAX. The contacts read
    # matches CONTACTS_JOIN: every Lead contact row, as it has no deleted_at.
    def changed_lead_ids(since)
      ids = Lead.with_deleted.where('leads.updated_at >= ?', since).limit(CHANGED_IDS_MAX + 1).pluck(:id)
      return nil if ids.size > CHANGED_IDS_MAX

      ids |= Contact.where(contactable_type: 'Lead').where('contacts.updated_at >= ?', since)
                    .limit(CHANGED_IDS_MAX + 1).pluck(:contactable_id)
      ids.size > CHANGED_IDS_MAX ? nil : ids
    end

    def encode_cursor(lead)
      Base64.urlsafe_encode64("#{lead.sync_key}|#{lead.id}", padding: false)
    end

    def decode_cursor(raw)
      decoded = Base64.urlsafe_decode64(raw.to_s)
      return nil unless decoded.match?(CURSOR_FORMAT)

      changed_at, id = decoded.split('|')
      [changed_at, id.to_i]
    rescue ArgumentError
      nil
    end

    def parse_time(raw)
      Time.zone.iso8601(raw.to_s)
    rescue ArgumentError
      nil
    end
  end
end
