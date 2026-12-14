# frozen_string_literal: true

module VoucherSplit
  # Checks a tenant after VoucherSplit::Backfill: every legacy voucher and line
  # has exactly one copy carrying the same figures, and nothing still points at
  # a legacy voucher that has a copy. Read-only.
  #
  # Ported from moc-base's lib/tasks/split_purchase_sale.rake (counts, money
  # sums, polymorphic re-wiring), plus line figures per product, own ledger
  # rows, child rows and deposits.
  class Verify
    HEADER_SUMS = %w[total_bill amount discount_price vat carriage loading].freeze
    LINE_SUMS   = %w[quantity total_sale_price total_cost_price].freeze

    Result = Struct.new(:name, :legacy, :copied, :ok)

    def initialize(connection: ApplicationRecord.connection)
      @conn = connection
      @backfill = Backfill.new(connection: connection)
    end

    def run
      return [] unless table?(Backfill::LEGACY_HEADERS)
      # A tenant without the split tables (or their legacy_psd_id /
      # legacy_psi_id columns) had nothing copied: that is the finding.
      if targets.empty?
        return [Result.new('split voucher tables present (sales, purchases, returns and their lines)',
                           'needed', 'missing: run db:migrate on this tenant', false)]
      end

      results = []
      targets.each do |t|
        types = legacy_ints(t[:kinds])
        legacy_headers = "#{Backfill::LEGACY_HEADERS} psd WHERE psd.transaction_type IN (#{types})"
        copies = "#{q(t[:header_table])} n WHERE n.legacy_psd_id IS NOT NULL"

        results << compare("#{t[:header_table]}: vouchers", count("FROM #{legacy_headers}"), count("FROM #{copies}"))
        HEADER_SUMS.each do |col|
          next unless column?(t[:header_table], col)

          results << compare("#{t[:header_table]}: sum #{col}",
                             sum("psd.#{q(col)}", "FROM #{legacy_headers}"), sum("n.#{q(col)}", "FROM #{copies}"))
        end

        legacy_lines = "#{Backfill::LEGACY_LINES} psi JOIN #{Backfill::LEGACY_HEADERS} psd ON psd.id = psi.purchase_sale_detail_id " \
                       "WHERE psd.transaction_type IN (#{types})"
        copied_lines = "#{q(t[:line_table])} l WHERE l.legacy_psi_id IS NOT NULL"
        results << compare("#{t[:line_table]}: lines", count("FROM #{legacy_lines}"), count("FROM #{copied_lines}"))
        LINE_SUMS.each do |col|
          results << compare("#{t[:line_table]}: #{col} by product/item",
                             grouped("psi.#{q(col)}", "psi", "FROM #{legacy_lines}"),
                             grouped("l.#{q(col)}", "l", "FROM #{copied_lines}"))
        end
        # Reports pick lines by kind, which must be their voucher's.
        results << compare("#{t[:line_table]}: lines whose kind is not their voucher's", 0,
                           count("FROM #{q(t[:line_table])} l JOIN #{q(t[:header_table])} n ON n.id = l.#{q(t[:fk])} " \
                                 'WHERE NOT (l.kind <=> n.kind)'))
      end

      results << compare('vouchers of no known type (not copied)', 0, unknown_type_count)
      results.concat(link_checks)
      results
    end

    private

    def targets
      @backfill.targets
    end

    def link_checks
      checks = []
      Backfill::CHILD_TABLES.each do |child|
        next unless column?(child, 'purchase_sale_detail_id')

        fks = targets.map { |t| t[:fk] }.select { |fk| column?(child, fk) }
        next if fks.empty?

        unlinked = count("FROM #{q(child)} c WHERE c.purchase_sale_detail_id IS NOT NULL AND " \
                         "#{fks.map { |fk| "c.#{q(fk)} IS NULL" }.join(' AND ')}")
        checks << compare("#{child}: rows still only on a legacy voucher", 0, unlinked)
      end

      if column?('ledger_books', 'purchase_sale_detail_id')
        fks  = targets.map { |t| t[:fk] }.select { |fk| column?('ledger_books', fk) }
        live = column?('ledger_books', 'deleted_at') ? 'AND lb.deleted_at IS NULL' : ''
        dep  = column?('ledger_books', 'sale_other_payment') ? 'AND COALESCE(lb.sale_other_payment, 0) = 0' : ''
        with_ledger = count("FROM (SELECT DISTINCT lb.purchase_sale_detail_id FROM ledger_books lb " \
                            "WHERE lb.purchase_sale_detail_id IS NOT NULL #{live} #{dep}) x")
        linked = count("FROM (SELECT DISTINCT lb.purchase_sale_detail_id FROM ledger_books lb " \
                       "WHERE lb.purchase_sale_detail_id IS NOT NULL #{live} #{dep} AND " \
                       "(#{fks.map { |fk| "lb.#{q(fk)} IS NOT NULL" }.join(' OR ')})) x")
        checks << compare('vouchers whose own ledger row reached the copy', with_ledger, linked)
      end

      if column?('ledger_books', 'sale_other_payment') && column?('ledger_books', 'sale_deposit_id')
        checks << compare('legacy deposits not mapped to a sale', 0,
                          count("FROM ledger_books WHERE COALESCE(sale_other_payment, 0) <> 0 AND sale_deposit_id IS NULL"))
      end

      stale = @backfill.polymorphic_pairs.sum do |table, type_col, id_col|
        count("FROM #{q(table)} x WHERE x.#{q(type_col)} IN ('PurchaseSaleDetail', 'PurchaseSaleItem') AND (" +
              targets.flat_map { |t|
                ["(x.#{q(type_col)} = 'PurchaseSaleDetail' AND EXISTS (SELECT 1 FROM #{q(t[:header_table])} n WHERE n.legacy_psd_id = x.#{q(id_col)}))",
                 "(x.#{q(type_col)} = 'PurchaseSaleItem' AND EXISTS (SELECT 1 FROM #{q(t[:line_table])} n WHERE n.legacy_psi_id = x.#{q(id_col)}))"]
              }.join(' OR ') + ')')
      end
      checks << compare('polymorphic rows still on a copied legacy voucher', 0, stale)

      # Rows naming a legacy voucher that no longer exists (deleted before the
      # split) have nothing to point at, so they are left as they are. Reported,
      # not failed.
      orphans = @backfill.polymorphic_pairs.sum do |table, type_col, id_col|
        count("FROM #{q(table)} x WHERE x.#{q(type_col)} = 'PurchaseSaleDetail' AND NOT EXISTS " \
              "(SELECT 1 FROM #{Backfill::LEGACY_HEADERS} psd WHERE psd.id = x.#{q(id_col)})")
      end
      checks << Result.new('(info) rows on a legacy voucher that no longer exists', '-', orphans, true)
      checks
    end

    def unknown_type_count
      known = targets.flat_map { |t| t[:kinds] }
      return count("FROM #{Backfill::LEGACY_HEADERS}") if known.empty?

      count("FROM #{Backfill::LEGACY_HEADERS} WHERE transaction_type IS NULL OR transaction_type NOT IN (#{legacy_ints(known)})")
    end

    def compare(name, legacy, copied)
      ok = legacy.is_a?(Hash) ? same_groups?(legacy, copied) : (legacy.to_f - copied.to_f).abs < 0.005
      Result.new(name, legacy.is_a?(Hash) ? "#{legacy.size} groups" : legacy, copied.is_a?(Hash) ? "#{copied.size} groups" : copied, ok)
    end

    def same_groups?(a, b)
      (a.keys | b.keys).all? { |k| (a[k].to_f - b[k].to_f).abs < 0.005 }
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

    def legacy_ints(kinds)
      kinds.map { |k| PurchaseSaleDetail.transaction_types.fetch(k) }.join(', ')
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
