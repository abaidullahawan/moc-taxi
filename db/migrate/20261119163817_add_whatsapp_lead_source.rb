# frozen_string_literal: true

# Every company gets a "WhatsApp" lead source by default (new companies get it
# from db/seed/pos/default_seed.rb). WhatsappLeadMaker already files chat
# leads under a source titled WhatsApp when the company has one; without it
# those leads had no source at all.
#
# Data only, and idempotent: a company that already has a WhatsApp source
# (any spelling, e.g. "Whatsapp") keeps it, and one that archived its own is
# not given it back. A company with no lead sources at all does not use the
# CRM (kiln, cold storage, POS) and is left alone.
class AddWhatsappLeadSource < ActiveRecord::Migration[6.1]
  def up
    return unless table_exists?(:lead_sources)
    return if select_value('SELECT COUNT(*) FROM lead_sources').to_i.zero?

    existing = select_value(<<~SQL.squish)
      SELECT COUNT(*) FROM lead_sources WHERE LOWER(REPLACE(TRIM(title), ' ', '')) = 'whatsapp'
    SQL
    return if existing.to_i.positive?

    now = connection.quote(Time.current.utc)
    execute(<<~SQL.squish)
      INSERT INTO lead_sources (title, code, created_at, updated_at)
      VALUES ('WhatsApp', 'whatsapp', #{now}, #{now})
    SQL
  end

  def down
    # Left in place: by now leads may point at it.
  end
end
