# frozen_string_literal: true

module CrmToLeadsMigration
  # Migrates one CRM SysUser (legacy /crms) into a Lead row for v2/tower/leads.
  class CrmSysUserToLeadMigrator
    MIGRATION_KEY = 'migrated_from_sys_user_id'
    # Idempotency: source SysUser Note / FollowUp ids already duplicated onto this Lead (CRM rows stay on SysUser).
    COPIED_NOTE_IDS_KEY = 'crm_migration_copied_note_ids'
    COPIED_FOLLOW_UP_IDS_KEY = 'crm_migration_copied_follow_up_ids'

    Result = Struct.new(:status, :lead_id, :message, keyword_init: true)

    class << self
      def call(sys_user_id, force: false)
        new(sys_user_id).call(force: force)
      end

      # Read-only report: eligible count + warnings for a sample of rows.
      def dry_run_report(scope:, from_id: 0, only_ids: nil, sample_limit: 20)
        rel = base_relation(scope)
        rel = rel.where('sys_users.id >= ?', from_id.to_i) if from_id.to_i.positive?

        lines = []
        lines << "Scope: #{scope} (default: for_crms_only = SysUser.where(for_crms: [true, false]) — same pool as /crms)"
        lines << "Eligible rows: #{rel.count}"

        sample =
          if only_ids.present?
            ids = normalize_id_list(only_ids)
            SysUser.where(id: ids).limit(sample_limit)
          else
            rel.limit(sample_limit)
          end

        warnings = []
        lookup = LookupCache.new
        sample.each do |su|
          warnings.concat(lookup.warnings_for(su))
        end
        lines << "Sample size: #{sample.size}"
        warnings.uniq.each { |w| lines << "  - #{w}" }
        lines.join("\n")
      end

      # Default CRM pool matches CrmsController#get_leads_scope_for_role and dashboard counts.
      def base_relation(scope)
        case scope.to_s
        when 'all', 'all_crm_visible'
          SysUser.all
        when 'for_crms_true'
          SysUser.where(for_crms: true)
        else
          # for_crms_only (rake default) and any unknown scope key
          SysUser.where(for_crms: [true, false])
        end
      end

      def normalize_id_list(only_ids)
        Array(only_ids).flat_map { |x| x.to_s.split(',') }.map(&:strip).reject(&:blank?).map(&:to_i).reject(&:zero?)
      end

      # Only non-deleted (default scope) leads block re-migration. Uses JSON_UNQUOTE on MySQL for reliable matching.
      def already_migrated?(sys_user_id)
        id = sys_user_id.to_i
        return false if id <= 0

        Lead.where(migration_marker_sql, id).exists?
      end

      # Removes any lead row (including soft-deleted) carrying this SysUser migration marker — use with FORCE_REMIGRATE.
      def destroy_leads_with_migration_marker!(sys_user_id)
        id = sys_user_id.to_i
        return 0 if id <= 0

        n = 0
        Lead.unscoped.where(migration_marker_sql, id).find_each do |lead|
          lead.really_destroy!
          n += 1
        end
        n
      end

      def migration_marker_sql
        key = MIGRATION_KEY
        case Lead.connection.adapter_name.downcase
        when 'mysql2', 'trilogy'
          "CAST(JSON_UNQUOTE(JSON_EXTRACT(COALESCE(leads.cms_data, '{}'), '$.#{key}')) AS UNSIGNED) = ?"
        else
          # SQLite / others
          "CAST(json_extract(COALESCE(leads.cms_data, '{}'), '$.#{key}') AS INTEGER) = ?"
        end
      end

      # Non-deleted Lead carrying migrated_from_sys_user_id for this SysUser (lowest id if duplicates).
      def migrated_lead_id(sys_user_id)
        sid = sys_user_id.to_i
        return nil if sid <= 0

        ids = Lead.where(migration_marker_sql, sid).order(:id).pluck(:id)
        if ids.size > 1
          Rails.logger.warn(
            "[CrmToLeadsMigration] #{ids.size} leads share #{MIGRATION_KEY}=#{sid}; syncing to lead_id=#{ids.first}"
          )
        end
        ids.first
      end
    end

    def initialize(sys_user_id)
      @sys_user_id = sys_user_id.to_i
    end

    def call(force: false)
      return Result.new(status: :skipped, message: 'invalid sys_user id') if @sys_user_id <= 0

      if force
        removed = self.class.destroy_leads_with_migration_marker!(@sys_user_id)
        Rails.logger.info("[CrmToLeadsMigration] force: removed #{removed} lead(s) for sys_user_id=#{@sys_user_id}") if removed.positive?
      elsif self.class.already_migrated?(@sys_user_id)
        lead_id = self.class.migrated_lead_id(@sys_user_id)
        return Result.new(status: :skipped, message: 'already migrated but lead not found') unless lead_id

        lead = Lead.find_by(id: lead_id)
        return Result.new(status: :skipped, message: 'already migrated but lead not found', lead_id: lead_id) unless lead

        copied_n, copied_f = copied_source_ids_for_lead(lead)
        notes_scope = Note.where(notable_type: 'SysUser', notable_id: @sys_user_id)
        notes_scope = notes_scope.where.not(id: copied_n) if copied_n.any?
        fus_scope = FollowUp.unscoped.where(followable_type: 'SysUser', followable_id: @sys_user_id, deleted_at: nil)
        fus_scope = fus_scope.where.not(id: copied_f) if copied_f.any?
        if notes_scope.empty? && fus_scope.empty?
          return Result.new(
            status: :skipped,
            message: 'already migrated, no new CRM notes/follow_ups to duplicate',
            lead_id: lead_id
          )
        end

        notes_copied, fus_copied = 0, 0
        ActiveRecord::Base.transaction do
          notes_copied, fus_copied = duplicate_crm_notes_and_follow_ups_to_lead!(@sys_user_id, lead)
        end
        return Result.new(
          status: :ok,
          lead_id: lead_id,
          message: "duplicated #{notes_copied} note(s), #{fus_copied} follow_up(s) (CRM originals unchanged)"
        )
      end

      sys_user = SysUser.find_by(id: @sys_user_id)
      return Result.new(status: :skipped, message: 'SysUser not found') unless sys_user

      ActiveRecord::Base.transaction do
        lead = build_lead(sys_user)
        lead.save!

        duplicate_contact!(sys_user, lead)
        notes_copied, fus_copied = duplicate_crm_notes_and_follow_ups_to_lead!(sys_user.id, lead)

        attach_profile_image!(sys_user, lead)
        preserve_timestamps!(lead, sys_user)

        msg = +'migrated'
        msg << " (duplicated #{notes_copied} note(s), #{fus_copied} follow_up(s); CRM originals unchanged)" if notes_copied.positive? || fus_copied.positive?
        Result.new(status: :ok, lead_id: lead.id, message: msg)
      end
    end

    private

    def build_lead(sys_user)
      lookup = LookupCache.new
        cms = stringify_cms(sys_user)
        cms[MIGRATION_KEY] = @sys_user_id
      if sys_user.gst.present?
        cms['short_details'] = sys_user.gst
      end

      assigned = sys_user.credit_status
      if assigned.present? && !Lead.assignee_user_id_valid_on_connection?(assigned)
        assigned = nil
      end

      Lead.new(
        code: unique_code(sys_user.code),
        cnic: sys_user.cnic,
        name: sys_user.name.presence || sys_user.code.presence || "Migrated lead #{sys_user.id}",
        status: sys_user.read_attribute(:status),
        occupation: sys_user.occupation,
        ntn: sys_user.ntn,
        father: sys_user.father,
        nom_name: sys_user.nom_name,
        nom_father: sys_user.nom_father,
        nom_cnic: sys_user.nom_cnic,
        nom_relation: sys_user.nom_relation,
        cms_data: cms,
        assigned_to_id: assigned,
        lead_project_id: lookup.lead_project_id(cms['project_name']),
        client_status_id: lookup.client_status_id(cms['client_status']),
        lead_status_id: lookup.lead_status_id(cms['deal_status']),
        lead_source_id: lookup.lead_source_id(cms['source'])
      )
    end

    def stringify_cms(sys_user)
      (sys_user.cms_data || {}).stringify_keys
    end

    def unique_code(base)
      return nil if base.blank?

      candidate = base.to_s.strip
      suffix = 0
      while Lead.unscoped.where(code: candidate).exists?
        suffix += 1
        candidate = "#{base}-m#{@sys_user_id}-#{suffix}"
      end
      candidate
    end

    def duplicate_contact!(sys_user, lead)
      contact = sys_user.contact
      return unless contact

      attrs = contact.attributes.except('id', 'created_at', 'updated_at', 'contactable_type', 'contactable_id', 'sys_user_id')
      new_c = lead.build_contact(attrs)
      new_c.save!
      new_c.update_columns(created_at: contact.created_at, updated_at: contact.updated_at)
    end

    def copied_source_ids_for_lead(lead)
      cms = (lead.cms_data || {}).stringify_keys
      n = Array(cms[COPIED_NOTE_IDS_KEY]).map(&:to_i).reject(&:zero?).uniq
      f = Array(cms[COPIED_FOLLOW_UP_IDS_KEY]).map(&:to_i).reject(&:zero?).uniq
      [n, f]
    end

    # Copies CRM notes/follow-ups onto the lead; SysUser rows are unchanged. Skips sources already recorded in lead.cms_data.
    # @return [Array(Integer, Integer)] counts of newly created notes and follow_ups
    def duplicate_crm_notes_and_follow_ups_to_lead!(sys_user_id, lead)
      lead_id = lead.id
      raise ArgumentError, 'lead must be persisted' if lead_id.blank?

      cms = (lead.reload.cms_data || {}).stringify_keys
      note_ids_done = Array(cms[COPIED_NOTE_IDS_KEY]).map(&:to_i).reject(&:zero?).uniq
      fu_ids_done = Array(cms[COPIED_FOLLOW_UP_IDS_KEY]).map(&:to_i).reject(&:zero?).uniq

      new_note_source_ids = []
      Note.where(notable_type: 'SysUser', notable_id: sys_user_id).find_each do |src|
        next if note_ids_done.include?(src.id)

        copy = Note.new(src.attributes.except('id', 'created_at', 'updated_at', 'notable_type', 'notable_id'))
        copy.notable_type = 'Lead'
        copy.notable_id = lead_id
        copy.save!
        copy.update_columns(created_at: src.created_at, updated_at: src.updated_at)
        new_note_source_ids << src.id
      end

      new_fu_source_ids = []
      FollowUp.unscoped.where(followable_type: 'SysUser', followable_id: sys_user_id, deleted_at: nil).find_each do |src|
        next if fu_ids_done.include?(src.id)

        attrs = src.attributes.except('id', 'created_at', 'updated_at', 'followable_type', 'followable_id', 'deleted_at')
        copy = FollowUp.new(attrs)
        copy.followable_type = 'Lead'
        copy.followable_id = lead_id
        copy.reminder_type = :leads
        copy.deleted_at = nil
        copy.save!
        copy.update_columns(created_at: src.created_at, updated_at: src.updated_at)
        new_fu_source_ids << src.id
      end

      if new_note_source_ids.any? || new_fu_source_ids.any?
        cms = (lead.reload.cms_data || {}).stringify_keys
        cms[COPIED_NOTE_IDS_KEY] = (Array(cms[COPIED_NOTE_IDS_KEY]).map(&:to_i) + new_note_source_ids).uniq
        cms[COPIED_FOLLOW_UP_IDS_KEY] = (Array(cms[COPIED_FOLLOW_UP_IDS_KEY]).map(&:to_i) + new_fu_source_ids).uniq
        lead.update_columns(cms_data: cms)
      end

      [new_note_source_ids.size, new_fu_source_ids.size]
    end

    def attach_profile_image!(sys_user, lead)
      return unless sys_user.profile_image.attached?

      lead.profile_image.attach(sys_user.profile_image.blob)
    end

    def preserve_timestamps!(lead, sys_user)
      lead.update_columns(created_at: sys_user.created_at, updated_at: sys_user.updated_at)
    end

    # Per-migrator lookups (fresh each transaction)
    class LookupCache
      def initialize
        @projects = LeadProject.all.map { |r| [normalize(r.title), r.id] }.to_h
        @client_statuses = ClientStatus.all.map { |r| [normalize(r.title), r.id] }.to_h
        @lead_statuses = LeadStatus.all.map { |r| [normalize(r.title), r.id] }.to_h
        @lead_sources = LeadSource.all.map { |r| [normalize(r.title), r.id] }.to_h
      end

      def lead_project_id(title)
        @projects[normalize(title)]
      end

      def client_status_id(title)
        @client_statuses[normalize(title)]
      end

      def lead_status_id(title)
        @lead_statuses[normalize(title)]
      end

      def lead_source_id(title)
        @lead_sources[normalize(title)]
      end

      def warnings_for(sys_user)
        w = []
        cms = (sys_user.cms_data || {}).stringify_keys
        if sys_user.credit_status.present? && !Lead.assignee_user_id_valid_on_connection?(sys_user.credit_status)
          w << "sys_user #{sys_user.id}: credit_status / agent User id #{sys_user.credit_status} missing on this DB — will set assigned_to_id nil"
        end
        if cms['project_name'].present? && lead_project_id(cms['project_name']).nil?
          w << "sys_user #{sys_user.id}: project_name #{cms['project_name'].inspect} did not match LeadProject.title"
        end
        if cms['client_status'].present? && client_status_id(cms['client_status']).nil?
          w << "sys_user #{sys_user.id}: client_status #{cms['client_status'].inspect} did not match ClientStatus.title"
        end
        if cms['deal_status'].present? && lead_status_id(cms['deal_status']).nil?
          w << "sys_user #{sys_user.id}: deal_status #{cms['deal_status'].inspect} did not match LeadStatus.title"
        end
        if cms['source'].present? && lead_source_id(cms['source']).nil?
          w << "sys_user #{sys_user.id}: source #{cms['source'].inspect} did not match LeadSource.title"
        end
        w
      end

      def normalize(str)
        str.to_s.strip.downcase
      end
    end
    private_constant :LookupCache
  end
end
