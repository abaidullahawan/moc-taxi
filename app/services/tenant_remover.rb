# frozen_string_literal: true

require 'fileutils'

# Deletes a tenant company: System Operator > Manage company > Delete.
# Developer only (SystemOperator::CompaniesController).
#
#   TenantRemover.new('acme', drop_database: true).run!   # => ["...", ...] notes
#
# What goes, in this order (each step is idempotent, so a failed delete can
# simply be run again):
#   1. central rows, in one transaction: the company's users and the rows
#      hanging off them, its subscription and payments, complaints, backup
#      records, API tokens, Facebook/Google accounts and lead flows, and the
#      company from every user's company switcher;
#   2. its config/database.yml entry;
#   3. its database, when asked and when no other entry uses it;
#   4. the New company build files.
#
# Users are removed with plain SQL rather than User#really_destroy!: a User's
# dependent: :destroy associations (contracts, ...) live in tenant databases,
# and destroy would run them against whichever company this process is
# pointed at -- not the one being deleted.
#
# A user who can work in other companies is NOT deleted with this one: a
# developer or system operator, or anyone whose switcher lists another
# company, is moved to the next company in their list (or to none).
class TenantRemover
  class Error < StandardError; end

  USER_CHILD_TABLES = %w[user_abilities user_permissions push_subscriptions qr_login_tickets].freeze

  attr_reader :company_type, :notes

  def initialize(company_type, drop_database:)
    raise Error, "Invalid company key #{company_type.inspect}" unless company_type.to_s.match?(TenantRegistry::KEY_FORMAT)

    @company_type  = company_type.to_s
    @drop_database = drop_database
    @database      = TenantRegistry.database_for(@company_type)
    @notes         = []
  end

  def run!
    remove_central_rows!
    unregister!
    drop_database! if @drop_database
    remove_build_files!
    Rails.cache.delete("company_sys_type/#{company_type}")
    Rails.logger.info("[TenantRemover] deleted #{company_type}: #{notes.join('; ')}")
    notes
  end

  # Why the database would be kept even when dropping was asked for.
  def self.drop_blocker(database, company_type)
    return 'it has no database.yml entry' if database.blank?
    return 'it is the central database' if database == TenantRegistry.central_database

    others = TenantRegistry.entries_using(database) - [TenantRegistry.env_key(company_type)]
    "#{others.join(', ')} also use#{'s' if others.one?} it" if others.any?
  end

  private

  def conn = User.connection
  def q(name) = conn.quote_table_name(name)
  def quoted_key = conn.quote(company_type)

  def table?(name) = conn.table_exists?(name)

  def ids_where(table, condition)
    return [] unless table?(table)

    conn.select_values("SELECT id FROM #{q(table)} WHERE #{condition}").map(&:to_i)
  end

  def delete_where(table, condition)
    return 0 unless table?(table)

    conn.delete("DELETE FROM #{q(table)} WHERE #{condition}")
  end

  def in_list(ids) = "IN (#{ids.join(',')})"

  def remove_central_rows!
    conn.transaction do
      remove_users!
      CompanyList.each_containing(conn, company_type) do |list|
        list.reject { |pair| pair[1].to_s == company_type }
      end

      subs = ids_where('subscriptions', "company_type = #{quoted_key}")
      if subs.any?
        delete_where('subscription_payments', "subscription_id #{in_list(subs)}")
        note(delete_where('subscriptions', "id #{in_list(subs)}"), 'subscription')
      end

      complaints = ids_where('complaints', "company_type = #{quoted_key}")
      if complaints.any?
        delete_where('complaint_responses', "complaint_id #{in_list(complaints)}")
        note(delete_where('complaints', "id #{in_list(complaints)}"), 'complaint')
      end

      tokens = ids_where('api_tokens', "company = #{quoted_key}")
      if tokens.any?
        delete_where('api_tokens', "parent_id #{in_list(tokens)}")
        note(delete_where('api_tokens', "id #{in_list(tokens)}"), 'API token')
      end

      flows = ids_where('lead_flows', "company = #{quoted_key}")
      delete_where('lead_flow_runs', "lead_flow_id #{in_list(flows)}") if flows.any? && conn.column_exists?('lead_flow_runs', 'lead_flow_id')
      delete_where('lead_flow_runs', "company = #{quoted_key}")
      note(delete_where('lead_flows', "company = #{quoted_key}"), 'lead flow')
      note(delete_where('facebook_accounts', "company = #{quoted_key}"), 'Facebook account')
      note(delete_where('google_accounts', "company = #{quoted_key}"), 'Google account')
      delete_where('db_backup_files', "company_type = #{quoted_key}")
    end
  end

  def remove_users!
    rows = conn.select_rows("SELECT id, roles_mask, company_list FROM users WHERE company_type = #{quoted_key}")
    keep_mask = User.mask_for(:developer) | User.mask_for(:system_operator)
    deleted = []
    moved   = 0

    rows.each do |id, mask, raw_list|
      others = Array(CompanyList.parse(raw_list)).map { |pair| pair[1].to_s }.reject { |v| v.blank? || v == company_type }
      if (mask.to_i & keep_mask).positive? || others.any?
        conn.update("UPDATE users SET company_type = #{others.first ? conn.quote(others.first) : 'NULL'} WHERE id = #{id.to_i}")
        moved += 1
      else
        deleted << id.to_i
      end
    end

    if deleted.any?
      USER_CHILD_TABLES.each { |t| delete_where(t, "user_id #{in_list(deleted)}") }
      delete_where('api_tokens', "user_id #{in_list(deleted)}")
      conn.update("UPDATE users SET created_by_id = NULL WHERE created_by_id #{in_list(deleted)}")
      conn.update("UPDATE users SET manager_id = NULL WHERE manager_id #{in_list(deleted)}") if conn.column_exists?('users', 'manager_id')
      delete_where('users', "id #{in_list(deleted)}")
    end
    note(deleted.size, 'user')
    @notes << "#{moved} multi-company user#{'s' unless moved == 1} moved to another company" if moved.positive?
  end

  def unregister!
    @notes << 'database.yml entry removed' if TenantRegistry.unregister!(company_type)
  end

  def drop_database!
    if (reason = self.class.drop_blocker(@database, company_type))
      @notes << "database kept: #{reason}"
      return
    end
    return @notes << "database #{@database} was already gone" unless ManagedCompany.database_exists?(@database)

    conn.execute("DROP DATABASE #{q(@database)}")
    @notes << "database #{@database} dropped"
  end

  def remove_build_files!
    FileUtils.rm_f(TenantProvisioner::Status.path(company_type))
    FileUtils.rm_f(TenantProvisioner::Status.log_path(company_type))
  end

  def note(count, what)
    @notes << "#{count} #{what}#{'s' unless count == 1} deleted" if count.to_i.positive?
  end
end
