# leads.code and sys_users.code had no index. Every new lead's code
# (Lead.generate_code), the new-lead form's live preview of it
# (LeadsController#next_code, sent while the name is typed), lead intake's
# customer code (LeadIntake#generate_unique_code), both uniqueness validations
# and the create's "already taken" check each read the whole table -- and the
# code generators did that once per number they tried. On 2026-11-17 one
# preview for a "SHA..." name ran 388 such scans (3.1 s) and one lead intake
# took 34 s, each holding the only Passenger worker. FirstFreeCode now reads
# a prefix's codes in one query; these indexes make that and the checks cheap.
#
# Not unique: the uniqueness checks are not race-safe, so a tenant may already
# hold duplicate codes, and a unique index would abort the migrate there.
#
# contacts had no index on its owner either, so every `lead.contact` (and a
# customer's) read the whole table: 500 of them, one per row, on a 500-row
# leads page -- 23 of that page's 30 s on production.
#
# Guarded, because migrations run per tenant database and tenant schemas differ.
# MySQL 8 builds secondary indexes in place without blocking writes.
class AddCodeIndexes < ActiveRecord::Migration[7.1]
  INDEXES = {
    leads: { 'index_leads_on_code' => %i[code] },
    sys_users: { 'index_sys_users_on_code' => %i[code] },
    contacts: { 'index_contacts_on_contactable' => %i[contactable_type contactable_id] }
  }.freeze

  def up
    INDEXES.each do |table, indexes|
      next unless table_exists?(table)

      indexes.each do |name, columns|
        next unless columns.all? { |column| column_exists?(table, column) }
        next if index_name_exists?(table, name)

        add_index table, columns, name: name
      end
    end
  end

  def down
    INDEXES.each do |table, indexes|
      indexes.each_key do |name|
        remove_index table, name: name if table_exists?(table) && index_name_exists?(table, name)
      end
    end
  end
end
