# frozen_string_literal: true

module OrderSplit
  # Checks a tenant after OrderSplit::Backfill: every legacy order and line has
  # its copy, with the same id and figures; ledger rows and payment plans name
  # their side; no polymorphic row still names a copied Order; and every order
  # has the same remaining balance it showed before the split. Read-only.
  #
  # The remaining check expects VoucherSplit::Backfill to have run (deliveries
  # are read from the split invoices).
  class Verify
    HEADER_SUMS = %w[total_bill amount discount_price carriage loading].freeze
    LINE_SUMS   = %w[quantity total_sale_price total_cost_price].freeze

    Result = VoucherSplit::Verify::Result

    def initialize(connection: ApplicationRecord.connection)
      @conn = connection
      @backfill = Backfill.new(connection: connection)
    end

    def run
      return [] unless table?(Backfill::LEGACY_HEADERS)

      results = []
      @backfill.sides.each do |side|
        legacy = "#{Backfill::LEGACY_HEADERS} o WHERE o.transaction_type IN (#{side[:type_ints].join(', ')})"
        copies = "#{q(side[:header_table])} n WHERE n.legacy_order_id IS NOT NULL"
        results << compare("#{side[:header_table]}: orders", count("FROM #{legacy}"), count("FROM #{copies}"))
        results << compare("#{side[:header_table]}: ids kept", 0, count("FROM #{copies} AND n.id <> n.legacy_order_id"))
        HEADER_SUMS.each do |col|
          results << compare("#{side[:header_table]}: sum #{col}", sum("o.#{q(col)}", "FROM #{legacy}"), sum("n.#{q(col)}", "FROM #{copies}"))
        end

        legacy_lines = "#{Backfill::LEGACY_LINES} i JOIN #{Backfill::LEGACY_HEADERS} o ON o.id = i.order_id " \
                       "WHERE o.transaction_type IN (#{side[:type_ints].join(', ')})"
        copied_lines = "#{q(side[:line_table])} l WHERE l.legacy_order_item_id IS NOT NULL"
        results << compare("#{side[:line_table]}: lines", count("FROM #{legacy_lines}"), count("FROM #{copied_lines}"))
        LINE_SUMS.each do |col|
          results << compare("#{side[:line_table]}: #{col} by product/item",
                             grouped("i.#{q(col)}", 'i', "FROM #{legacy_lines}"), grouped("l.#{q(col)}", 'l', "FROM #{copied_lines}"))
        end

        Backfill::LINKED_TABLES.each do |table|
          next unless column?(table, 'order_id') && column?(table, side[:fk])

          unlinked = count("FROM #{q(table)} x JOIN #{q(side[:header_table])} n ON n.legacy_order_id = x.order_id " \
                           "WHERE x.#{q(side[:fk])} IS NULL")
          results << compare("#{table}: rows of a #{side[:header].underscore.humanize.downcase} not linked to it", 0, unlinked)
        end

        results << remaining_check(side)
        results << cross_side_check(side)
      end

      known = @backfill.sides.flat_map { |side| side[:type_ints] }
      results << compare('orders of no known type (not copied)', 0,
                         count("FROM #{Backfill::LEGACY_HEADERS} WHERE transaction_type IS NULL OR transaction_type NOT IN (#{known.join(', ')})"))
      results << compare('order lines on no order (not copied)', 0,
                         count("FROM #{Backfill::LEGACY_LINES} i WHERE NOT EXISTS (SELECT 1 FROM #{Backfill::LEGACY_HEADERS} o WHERE o.id = i.order_id)"))
      results.concat(polymorphic_checks)
      results
    end

    private

    # An order's remaining, as the legacy order list worked it out (its legacy
    # vouchers plus the side's split invoices made before the voucher split was
    # copied) against what the side's order shows now (the side's split
    # invoices, copies included). A difference means a delivery that was not
    # copied, or a legacy voucher of the other side.
    def remaining_check(side)
      deliveries_now = side[:header] == 'SaleOrder' ? %w[sales sale_returns] : %w[purchases purchase_returns]
      present = deliveries_now.select { |t| column?(t, 'order_id') }
      native  = [deliveries_now.first].select { |t| column?(t, 'order_id') && column?(t, 'legacy_psd_id') }

      before = delivery_sums(side, (column?('purchase_sale_details', 'order_id') ? ['purchase_sale_details'] : []) + native,
                             native_only: native)
      after  = delivery_sums(side, present)
      orders = (before.keys | after.keys)
      differing = orders.reject { |id| (before.fetch(id, 0.0) - after.fetch(id, 0.0)).abs < 0.005 }
      Result.new("#{side[:header_table]}: remaining balance unchanged",
                 "#{orders.size} orders", differing.empty? ? 'all equal' : "#{differing.size} differ, e.g. ##{differing.first(5).join(', #')}",
                 differing.empty?)
    end

    # Split invoices of the other side that name one of this side's orders (a
    # purchase against a sale order). The legacy order counted them; after the
    # split an invoice names an order of its own side only, so these no longer
    # count against the order. Listed for review, not failed: there is no right
    # side to move them to.
    def cross_side_check(side)
      other = side[:header] == 'SaleOrder' ? %w[purchases purchase_returns] : %w[sales sale_returns]
      rows = other.select { |t| column?(t, 'order_id') }.flat_map do |table|
        live = column?(table, 'deleted_at') ? 'AND d.deleted_at IS NULL' : ''
        @conn.select_rows("SELECT d.id, d.order_id FROM #{q(table)} d WHERE d.order_id IN (SELECT id FROM #{q(side[:header_table])}) " \
                          "AND d.order_id IN (SELECT legacy_order_id FROM #{q(side[:header_table])}) #{live}")
             .map { |id, order_id| "#{table.singularize} ##{id} -> order ##{order_id}" }
      end
      Result.new("(review) other-side invoices naming a #{side[:header].underscore.humanize.downcase}", '-',
                 rows.empty? ? 'none' : "#{rows.size}: #{rows.first(5).join(', ')}", true)
    end

    # { order id => delivered discount + amount } over the given tables.
    def delivery_sums(side, tables, native_only: [])
      tables.each_with_object(Hash.new(0.0)) do |table, acc|
        where = ["d.order_id IN (SELECT id FROM #{q(side[:header_table])})"]
        where << 'd.deleted_at IS NULL' if column?(table, 'deleted_at')
        where << 'd.legacy_psd_id IS NULL' if native_only.include?(table)
        @conn.select_rows("SELECT d.order_id, SUM(COALESCE(d.discount_price, 0) + COALESCE(d.amount, 0)) FROM #{q(table)} d " \
                          "WHERE #{where.join(' AND ')} GROUP BY d.order_id")
             .each { |id, total| acc[id] += total.to_f }
      end
    end

    def polymorphic_checks
      pairs = TenantSchema.polymorphic_pairs(@conn)
      stale = pairs.sum do |table, type_col, id_col|
        @backfill.sides.sum do |side|
          count("FROM #{q(table)} x WHERE x.#{q(type_col)} = 'Order' AND EXISTS " \
                "(SELECT 1 FROM #{q(side[:header_table])} n WHERE n.legacy_order_id = x.#{q(id_col)})")
        end
      end
      orphans = pairs.sum do |table, type_col, id_col|
        count("FROM #{q(table)} x WHERE x.#{q(type_col)} = 'Order' AND NOT EXISTS " \
              "(SELECT 1 FROM #{Backfill::LEGACY_HEADERS} o WHERE o.id = x.#{q(id_col)})")
      end
      [compare('polymorphic rows still on a copied legacy order', 0, stale),
       Result.new('(info) rows on a legacy order that no longer exists', '-', orphans, true)]
    end

    def compare(name, legacy, copied)
      ok = legacy.is_a?(Hash) ? (legacy.keys | copied.keys).all? { |k| (legacy[k].to_f - copied[k].to_f).abs < 0.005 } : (legacy.to_f - copied.to_f).abs < 0.005
      Result.new(name, legacy.is_a?(Hash) ? "#{legacy.size} groups" : legacy, copied.is_a?(Hash) ? "#{copied.size} groups" : copied, ok)
    end

    def count(from_sql)
      @conn.select_value("SELECT COUNT(*) #{from_sql}").to_i
    end

    def sum(expr, from_sql)
      @conn.select_value("SELECT COALESCE(SUM(#{expr}), 0) #{from_sql}").to_f
    end

    def grouped(expr, alias_name, from_sql)
      @conn.select_rows("SELECT #{alias_name}.product_id, #{alias_name}.item_id, COALESCE(SUM(#{expr}), 0) #{from_sql} " \
                        "GROUP BY #{alias_name}.product_id, #{alias_name}.item_id")
           .to_h { |product, item, total| [[product, item], total.to_f] }
    end

    def table?(name)
      @conn.data_source_exists?(name)
    end

    def column?(table, column)
      table?(table) && @conn.columns(table).any? { |c| c.name == column }
    end

    def q(name)
      @conn.quote_column_name(name)
    end
  end
end
