# frozen_string_literal: true

# Speeds V2 CRM summary dashboards (date-range filters, GROUP BY on created_at, polymorphic in-subquery joins).
class AddCrmAnalyticsIndexes < ActiveRecord::Migration[6.1]
  def up
    unless index_exists?(:leads, :created_at, name: 'index_leads_on_created_at')
      add_index :leads, :created_at, name: 'index_leads_on_created_at'
    end

    unless index_exists?(:leads, %i[assigned_to_id created_at], name: 'index_leads_on_assigned_to_id_and_created_at')
      add_index :leads, %i[assigned_to_id created_at], name: 'index_leads_on_assigned_to_id_and_created_at'
    end

    unless index_exists?(:follow_ups, %i[followable_type followable_id date], name: 'index_follow_ups_lead_and_date')
      add_index :follow_ups, %i[followable_type followable_id date], name: 'index_follow_ups_lead_and_date'
    end

    unless index_exists?(:notes, %i[notable_type notable_id created_at], name: 'index_notes_lead_notable_and_created_at')
      add_index :notes, %i[notable_type notable_id created_at], name: 'index_notes_lead_notable_and_created_at'
    end
  end

  def down
    remove_index :notes, name: 'index_notes_lead_notable_and_created_at' if index_exists?(:notes, name: 'index_notes_lead_notable_and_created_at')
    remove_index :follow_ups, name: 'index_follow_ups_lead_and_date' if index_exists?(:follow_ups, name: 'index_follow_ups_lead_and_date')
    remove_index :leads, name: 'index_leads_on_assigned_to_id_and_created_at' if index_exists?(:leads, name: 'index_leads_on_assigned_to_id_and_created_at')
    remove_index :leads, name: 'index_leads_on_created_at' if index_exists?(:leads, name: 'index_leads_on_created_at')
  end
end
