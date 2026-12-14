# frozen_string_literal: true

# Schema questions the data backfills ask of one tenant's database, whose
# schema can differ from the next tenant's.
module TenantSchema
  module_function

  # Every polymorphic <x>_type / <x>_id pair in the schema (payments,
  # expense_entries, follow_ups, links, remarks, attachments, PaperTrail
  # versions ...): found from the tables rather than listed.
  def polymorphic_pairs(conn)
    (conn.tables - %w[schema_migrations ar_internal_metadata]).flat_map do |table|
      cols = conn.columns(table).map(&:name)
      cols.grep(/_type\z/).filter_map do |type_col|
        id_col = type_col.sub(/_type\z/, '_id')
        [table, type_col, id_col] if cols.include?(id_col)
      end
    end
  end
end
