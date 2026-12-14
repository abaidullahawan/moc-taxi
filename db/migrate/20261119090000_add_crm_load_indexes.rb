# Indexes for the CRM queries that took most of production's database time
# (production.log, 2026-11-17 21:00 to 2026-11-19 07:11, aazestate: 15k
# leads, 30k contacts, 7k follow-ups):
#
# * follow_ups (assigned_to_id, is_read, deleted_at): the navbar bell's
#   unread count runs on every page, the CRM heartbeat included -- 5,500
#   full scans of follow_ups in that log. Covering, so the count reads the
#   index only.
# * follow_ups (created_at): "follow-ups added today".
# * contacts: the lead duplicate check (LeadDuplicates, on every leads page
#   and lead page, 220 ms each) and the WhatsApp dock's CRM names
#   (WhatsappInbox#crm_names) match phones on their last 10 digits and emails
#   case-blind, through expressions no index served, so each read every
#   contact. MySQL 8 functional indexes on exactly those expressions. The
#   expressions must stay identical to WhatsappInbox::CRM_MOBILE_SQL /
#   LeadDuplicates' email match, and their literals carry _utf8mb4 so they
#   read the same on a utf8 (utf8mb3) and a utf8mb4 connection; without the
#   introducers MySQL does not match the query to the index.
# * contacts (contactable_type, updated_at) and leads (updated_at): the
#   external app's /api/leads poll (once a minute, day and night) asks for
#   leads changed after a cursor; it grouped every contact on each poll
#   (195 ms). Api::LeadsApiController now finds the changed ids through these.
#
# Guarded per step, because migrations run per tenant database and tenant
# schemas differ. MySQL 8 builds secondary indexes in place without blocking
# writes.
class AddCrmLoadIndexes < ActiveRecord::Migration[7.1]
  INDEXES = {
    follow_ups: {
      'index_follow_ups_on_assigned_to_read' => %i[assigned_to_id is_read deleted_at],
      'index_follow_ups_on_created_at' => %i[created_at]
    },
    contacts: { 'index_contacts_on_type_and_updated_at' => %i[contactable_type updated_at] },
    leads: { 'index_leads_on_updated_at' => %i[updated_at] }
  }.freeze

  MOBILE_TAIL = "RIGHT(REPLACE(REPLACE(REPLACE(REPLACE(REPLACE(mobile, _utf8mb4'-', _utf8mb4''), " \
                "_utf8mb4' ', _utf8mb4''), _utf8mb4'+', _utf8mb4''), _utf8mb4'(', _utf8mb4''), " \
                "_utf8mb4')', _utf8mb4''), 10)"
  EXPRESSIONS = {
    'index_contacts_on_mobile_tail' => [:mobile, MOBILE_TAIL],
    'index_contacts_on_email_key' => [:email, 'LOWER(TRIM(email))']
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

    return unless table_exists?(:contacts) && connection.supports_expression_index?

    EXPRESSIONS.each do |name, (column, expression)|
      next unless column_exists?(:contacts, column) && column_exists?(:contacts, :contactable_type)
      next if index_name_exists?(:contacts, name)

      execute "ALTER TABLE contacts ADD INDEX #{quote_column_name(name)} (contactable_type, (#{expression}))"
    end
  end

  def down
    names = INDEXES.transform_values(&:keys).merge(contacts: INDEXES[:contacts].keys + EXPRESSIONS.keys)
    names.each do |table, list|
      list.each do |name|
        remove_index table, name: name if table_exists?(table) && index_name_exists?(table, name)
      end
    end
  end
end
