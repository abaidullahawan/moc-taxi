# frozen_string_literal: true

# The voucher tables' amounts, quantities and rates were MySQL FLOAT: four
# bytes, about seven significant digits kept and six read back. A bill of
# 1,353,656.80 was stored as 1,353,656.75 and showed as 1,353,660 -- and once
# an edit saved what it had read, 1,353,660 was what the database held. They
# become DECIMAL: amounts (15,2), as gst and gst_amount already are, and
# quantities and per-unit rates (15,4).
#
# The legacy purchase_sale_* and orders tables go too: VoucherSplit and
# OrderSplit backfill the split tables from them with INSERT ... SELECT, so a
# tenant imported later copies decimals into decimals, not FLOAT noise.
#
# Every step is guarded on its own, because tenant schemas differ (aazestate
# has no sale_items) and MySQL does not roll DDL back: only a table that exists
# and a column that is still FLOAT changes, so a re-run skips what is done. A
# column holding a value too big for its DECIMAL stays FLOAT and is reported.
#
# Each converted value is then put back to the number that was typed, as far
# as FLOAT kept it. MySQL converts from the exact binary value, so 1234.56
# (held as 1234.56005859375) would become 1234.5601 and 300000.1 300000.09;
# the clean-up takes the shortest number of 6 to 8 significant digits that
# FLOAT holds the same way (1234.56, 300000.1, 1353656.8). Digits FLOAT never
# kept stay lost (9,876,543.21 was held as 9,876,543).
#
# The models read these columns as Float still (FloatAmounts).
class ChangeVoucherAmountsToDecimal < ActiveRecord::Migration[7.1]
  AMOUNT = { precision: 15, scale: 2 }.freeze
  RATE   = { precision: 15, scale: 4 }.freeze
  # Quantities and per-unit rates; every other column below is an amount.
  RATES = %w[quantity cost_price sale_price remaining_quantity extra_quantity balance_qty
             marla square_feet vat_prct].freeze

  HEADER = %w[total_bill amount discount_price carriage loading labour party_rent vat vat_prct
              service_charge].freeze
  LINE = %w[quantity cost_price sale_price total_cost_price total_sale_price discount_price
            remaining_quantity extra_expence extra_quantity panelty_pandri rent_pandri
            total_pandri_bill marla square_feet thakadar_mazdoori balance_qty].freeze

  TABLES = {
    sales: HEADER, sale_items: LINE,
    purchases: HEADER, purchase_items: LINE,
    sale_returns: HEADER, sale_return_items: LINE,
    purchase_returns: HEADER, purchase_return_items: LINE,
    sale_orders: HEADER, sale_order_items: LINE,
    purchase_orders: HEADER, purchase_order_items: LINE,
    settlements: HEADER, settlement_items: LINE,
    purchase_sale_details: HEADER, purchase_sale_items: LINE,
    orders: HEADER, order_items: LINE
  }.freeze

  # Rows per clean-up UPDATE, so no single statement holds a big table.
  BATCH = 20_000

  # The helpers below go to `connection` directly: through the migration's own
  # method_missing every one of them, the clean-up SQL included, is printed.
  def up
    restore = cast_as_float?
    say 'MySQL has no CAST(... AS FLOAT) (before 8.0.17): values keep its own rounding to the scale' unless restore

    TABLES.each do |table, names|
      next unless connection.table_exists?(table)

      cols = convertible(table, names)
      next if cols.empty?

      say_with_time "#{table}: #{cols.size} columns to DECIMAL" do
        # One ALTER per table: each copies the whole table.
        connection.change_table(table, bulk: true) do |t|
          cols.each { |name, opts| t.change name, :decimal, **opts }
        end
        restore_typed_values(table, cols.keys) if restore
      end
    end
  end

  def down
    TABLES.each do |table, names|
      next unless connection.table_exists?(table)

      cols = connection.columns(table).select do |c|
        names.include?(c.name) && c.type == :decimal &&
          [AMOUNT, RATE].include?({ precision: c.precision, scale: c.scale })
      end
      next if cols.empty?

      say_with_time "#{table}: #{cols.size} columns back to FLOAT" do
        connection.change_table(table, bulk: true) { |t| cols.each { |c| t.change c.name, :float } }
      end
    end
  end

  private

  # { column => DECIMAL options } for +names+ that +table+ has as FLOAT and
  # whose values fit.
  def convertible(table, names)
    floats = connection.columns(table).select { |c| names.include?(c.name) && c.sql_type.start_with?('float') }.map(&:name)
    return {} if floats.empty?

    maxima = connection.select_rows(
      "SELECT #{floats.map { |c| "MAX(ABS(#{q(c)}))" }.join(', ')} FROM #{connection.quote_table_name(table)}"
    ).first
    floats.zip(maxima).each_with_object({}) do |(name, max), out|
      opts = RATES.include?(name) ? RATE : AMOUNT
      # Less one, so a value the scale rounds up still fits.
      limit = 10**(opts[:precision] - opts[:scale]) - 1
      if max.to_f >= limit
        say "#{table}.#{name} stays FLOAT: it holds #{max}, too big for DECIMAL(#{opts[:precision]},#{opts[:scale]})"
      else
        out[name] = opts
      end
    end
  end

  # Returns the number of rows changed, which say_with_time prints.
  def restore_typed_values(table, names)
    quoted = connection.quote_table_name(table)
    sets = names.map { |name| "#{q(name)} = #{shortest_sql(q(name))}" }.join(', ')
    return connection.update("UPDATE #{quoted} SET #{sets}") unless connection.column_exists?(table, :id)

    low, high = connection.select_rows("SELECT MIN(id), MAX(id) FROM #{quoted}").first
    return 0 if low.nil?

    (low.to_i..high.to_i).step(BATCH).sum do |from|
      connection.update("UPDATE #{quoted} SET #{sets} WHERE id BETWEEN #{from} AND #{from + BATCH - 1}")
    end
  end

  def q(column)
    connection.quote_column_name(column)
  end

  # +col+ as the shortest number of 6, 7 or 8 significant digits that FLOAT
  # holds as it holds +col+, else +col+ unchanged. Zero and NULL are left
  # alone (LOG10 has no answer for zero).
  def shortest_sql(col)
    magnitude = "FLOOR(LOG10(ABS(#{col})))"
    whens = (6..8).map do |digits|
      rounded = "ROUND(#{col}, #{digits - 1} - #{magnitude})"
      "WHEN CAST(#{rounded} AS FLOAT) = CAST(#{col} AS FLOAT) THEN #{rounded}"
    end
    "CASE WHEN #{col} IS NULL OR #{col} = 0 THEN #{col} #{whens.join(' ')} ELSE #{col} END"
  end

  def cast_as_float?
    connection.select_value('SELECT CAST(1.5 AS FLOAT)')
    true
  rescue ActiveRecord::StatementInvalid
    false
  end
end
