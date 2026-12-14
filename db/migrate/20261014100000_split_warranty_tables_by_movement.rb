# Warranties In / Out list serials by the way they moved, not by the side of
# the voucher:
#
#   warranties_in   purchases, sale returns, customer-side Damage / Settlements
#   warranties_out  sales, purchase returns, supplier-side Damage / Settlements
#
# They were split by side (purchase / sale), so a sale return was on Out and a
# purchase return on In. Each table gets the voucher keys of the other side
# (a sale return on In, a purchase return on Out; a return-kind invoice keeps
# its sale_id / purchase_id), then the rows that now belong to the other table
# move across. The app (WarrantySerials) keeps them that way from here on.
#
# Tenant schemas differ, so every step is guarded on its own (MySQL does not
# roll DDL back; a half-run must finish on a retry).
class SplitWarrantyTablesByMovement < ActiveRecord::Migration[7.1]
  KEYS = { warranties_in: %i[sale_id sale_return_id], warranties_out: %i[purchase_id purchase_return_id] }.freeze
  MOVEMENT = { warranties_in: 'in', warranties_out: 'out' }.freeze
  SIDE = { warranties_in: 'purchase', warranties_out: 'sale' }.freeze
  # A side's own returns and damages move against it (SerialNumber::AGAINST_SIDE).
  AGAINST_SIDE = { 'purchase' => %w[PurchaseReturn InwardReturn Damage Settlement],
                   'sale' => %w[SaleReturn OutWardReturn Damage Settlement] }.freeze

  def up
    return unless table_exists?(:serial_numbers) && column_exists?(:serial_numbers, :side)

    KEYS.each do |table, keys|
      next unless table_exists?(table)

      keys.each do |key|
        add_column table, key, :bigint unless column_exists?(table, key)
        add_index table, key unless index_exists?(table, key)
      end
    end
    KEYS.each_key do |table|
      resplit(table, movement_sql, MOVEMENT.fetch(table)) if table_exists?(table)
    end
  end

  # Back to one side per table, then the added keys go.
  def down
    return unless table_exists?(:serial_numbers) && column_exists?(:serial_numbers, :side)

    KEYS.each_key do |table|
      resplit(table, 's.side', SIDE.fetch(table)) if table_exists?(table)
    end
    KEYS.each do |table, keys|
      next unless table_exists?(table)

      keys.each { |key| remove_column table, key if column_exists?(table, key) }
    end
  end

  private

  # 'in' / 'out' for a serial_numbers row aliased s.
  def movement_sql
    kind = "COALESCE(s.serial_type, '')"
    branches = { 'purchase' => %w[in out], 'sale' => %w[out in] }.map do |side, (usual, against)|
      list = AGAINST_SIDE.fetch(side).map { |k| quote(k) }.join(', ')
      "WHEN #{quote(side)} THEN CASE WHEN #{kind} IN (#{list}) THEN #{quote(against)} ELSE #{quote(usual)} END"
    end
    "CASE s.side #{branches.join(' ')} END"
  end

  # +table+ holds exactly the serial_numbers rows whose +which+ is +value+:
  # those it held that do not are deleted, those it lacks are copied in.
  def resplit(table, which, value)
    t = quote_table_name(table)
    sn = quote_table_name(:serial_numbers)
    matches = "(#{which}) = #{quote(value)}"
    execute "DELETE w FROM #{t} w JOIN #{sn} s ON s.id = w.serial_number_id WHERE NOT (#{matches})"

    columns = (connection.columns(table).map(&:name) & connection.columns(:serial_numbers).map(&:name)) -
              %w[id serial_number_id side]
    list = columns.map { |c| quote_column_name(c) }
    execute <<~SQL.squish
      INSERT INTO #{t} (serial_number_id, #{list.join(', ')})
      SELECT s.id, #{list.map { |c| "s.#{c}" }.join(', ')} FROM #{sn} s
      WHERE #{matches} AND NOT EXISTS (SELECT 1 FROM #{t} w WHERE w.serial_number_id = s.id)
      ORDER BY s.id
    SQL
  end
end
