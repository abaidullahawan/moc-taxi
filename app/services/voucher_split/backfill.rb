# frozen_string_literal: true

module VoucherSplit
  # Copies the legacy vouchers (purchase_sale_details + purchase_sale_items)
  # into the split tables (purchases, purchase_returns, sales, sale_returns and
  # their line tables), and points everything that referred to a legacy
  # voucher at its copy.
  #
  # The copies keep the legacy id in legacy_psd_id / legacy_psi_id; new rows get
  # new ids, since the split tables already hold vouchers of their own.
  #
  # Plain SQL throughout, so no model callback runs: stock, account payments and
  # ledger rows were all written when the legacy voucher was saved, and must not
  # be written again. The legacy rows themselves are left untouched.
  #
  # Every step skips what an earlier run already did, so a run can be repeated,
  # and a whole tenant runs in one transaction (dry_run rolls it back).
  class Backfill
    LEGACY_HEADERS = 'purchase_sale_details'
    LEGACY_LINES   = 'purchase_sale_items'

    # Where each legacy transaction_type lands, by enum name.
    TARGETS = [
      { header: 'Purchase',       line: 'PurchaseItem',       fk: 'purchase_id',        kinds: %w[Purchase InWard] },
      { header: 'PurchaseReturn', line: 'PurchaseReturnItem', fk: 'purchase_return_id', kinds: %w[PurchaseReturn InwardReturn] },
      { header: 'Sale',           line: 'SaleItem',           fk: 'sale_id',            kinds: %w[Sale OutWard ReSaleDeal NewSaleDeal] },
      { header: 'SaleReturn',     line: 'SaleReturnItem',     fk: 'sale_return_id',     kinds: %w[SaleReturn OutWardReturn] }
    ].freeze

    # Tables whose rows belong to one voucher through purchase_sale_detail_id,
    # and carry the split tables' own foreign keys alongside it.
    CHILD_TABLES = %w[salary_details product_warranties].freeze

    # Never copied column by column: the key, the legacy type (it becomes
    # `kind`), the mapping columns and soft-delete state (legacy rows have none).
    SKIP_COLUMNS = %w[id transaction_type kind legacy_psd_id legacy_psi_id deleted_at purchase_sale_detail_id].freeze

    attr_reader :report

    def initialize(connection: ApplicationRecord.connection)
      @conn   = connection
      @report = Hash.new { |h, k| h[k] = 0 }
      @notes  = []
    end

    def run(dry_run: false)
      unless table?(LEGACY_HEADERS) && table?(LEGACY_LINES)
        @notes << 'no legacy voucher tables; nothing to do'
        return summary
      end

      @conn.transaction do
        targets.each { |t| copy_headers(t) }
        targets.each { |t| relink_purchase_ids(t) }
        targets.each { |t| copy_lines(t) }
        targets.each { |t| fill_line_kinds(t) }
        targets.each { |t| repoint_children(t) }
        repoint_own_ledger_rows
        map_deposits
        rewire_polymorphics
        raise ActiveRecord::Rollback if dry_run
      end
      summary
    end

    def summary
      { counts: @report.to_h, notes: @notes }
    end

    # The targets this tenant can take: both of a target's tables must exist.
    def targets
      @targets ||= TARGETS.filter_map do |t|
        header = t[:header].constantize
        line   = t[:line].constantize
        if table?(header.table_name) && table?(line.table_name) &&
           column?(header.table_name, 'legacy_psd_id') && column?(line.table_name, 'legacy_psi_id')
          t.merge(header_table: header.table_name, line_table: line.table_name,
                  header_kinds: header.kinds, line_kinds: line.kinds)
        else
          @notes << "#{header.table_name}: missing table or mapping column, skipped"
          nil
        end
      end
    end

    def polymorphic_pairs
      @polymorphic_pairs ||= TenantSchema.polymorphic_pairs(@conn)
    end

    private

    def copy_headers(t)
      cols = shared_columns(LEGACY_HEADERS, t[:header_table]) - ['purchase_id']
      list = cols.map { |c| q(c) }.join(', ')
      sql = <<~SQL
        INSERT INTO #{q(t[:header_table])} (#{list}, #{q('kind')}, #{q('legacy_psd_id')})
        SELECT #{cols.map { |c| "psd.#{q(c)}" }.join(', ')}, #{kind_case('psd', t[:kinds], t[:header_kinds])}, psd.id
        FROM #{q(LEGACY_HEADERS)} psd
        WHERE psd.transaction_type IN (#{legacy_type_ints(t[:kinds])})
          AND NOT EXISTS (SELECT 1 FROM #{q(t[:header_table])} n WHERE n.legacy_psd_id = psd.id)
      SQL
      @report["#{t[:header_table]} copied"] += @conn.exec_update(sql)
    end

    # purchase_sale_details.purchase_id links a salesman's sale to the purchase
    # it came from (another legacy voucher). Recomputed from the legacy rows on
    # every run, so it stays right however often the backfill runs.
    def relink_purchase_ids(t)
      return unless column?(t[:header_table], 'purchase_id') && column?(LEGACY_HEADERS, 'purchase_id')
      return unless (purchases = targets.find { |x| x[:header] == 'Purchase' })

      sql = <<~SQL
        UPDATE #{q(t[:header_table])} n
        JOIN #{q(LEGACY_HEADERS)} psd ON psd.id = n.legacy_psd_id
        JOIN #{q(purchases[:header_table])} p ON p.legacy_psd_id = psd.purchase_id
        SET n.purchase_id = p.id
        WHERE n.legacy_psd_id IS NOT NULL AND NOT (n.purchase_id <=> p.id)
      SQL
      @report["#{t[:header_table]} purchase links"] += @conn.exec_update(sql)
    end

    def copy_lines(t)
      cols = shared_columns(LEGACY_LINES, t[:line_table]) - [t[:fk]]
      list = cols.map { |c| q(c) }.join(', ')
      sql = <<~SQL
        INSERT INTO #{q(t[:line_table])} (#{list}, #{q(t[:fk])}, #{q('kind')}, #{q('legacy_psi_id')})
        SELECT #{cols.map { |c| "psi.#{q(c)}" }.join(', ')}, n.id, #{kind_case('psd', t[:kinds], t[:line_kinds])}, psi.id
        FROM #{q(LEGACY_LINES)} psi
        JOIN #{q(LEGACY_HEADERS)} psd ON psd.id = psi.purchase_sale_detail_id
        JOIN #{q(t[:header_table])} n ON n.legacy_psd_id = psd.id
        WHERE NOT EXISTS (SELECT 1 FROM #{q(t[:line_table])} l WHERE l.legacy_psi_id = psi.id)
      SQL
      @report["#{t[:line_table]} copied"] += @conn.exec_update(sql)
    end

    # Split-flow lines saved before lines took their voucher's kind
    # (VoucherLineItem#inherit_voucher_kind) have none, and reports pick lines
    # by kind. A line table's kind enum matches its voucher table's, value for
    # value, so the voucher's is copied as it is.
    def fill_line_kinds(t)
      sql = <<~SQL
        UPDATE #{q(t[:line_table])} l
        JOIN #{q(t[:header_table])} n ON n.id = l.#{q(t[:fk])}
        SET l.kind = n.kind
        WHERE l.kind IS NULL AND n.kind IS NOT NULL
      SQL
      @report["#{t[:line_table]} kind filled"] += @conn.exec_update(sql)
    end

    def repoint_children(t)
      CHILD_TABLES.each do |child|
        next unless table?(child) && column?(child, 'purchase_sale_detail_id') && column?(child, t[:fk])

        sql = <<~SQL
          UPDATE #{q(child)} c
          JOIN #{q(t[:header_table])} n ON n.legacy_psd_id = c.purchase_sale_detail_id
          SET c.#{q(t[:fk])} = n.id
          WHERE c.#{q(t[:fk])} IS NULL
        SQL
        @report["#{child} -> #{t[:header_table]}"] += @conn.exec_update(sql)
      end
    end

    # A voucher's own ledger row (Purchase/Sale#ledger_book, through
    # purchase_id / sale_id ...) is the first live, non-deposit row that names
    # it. Later rows naming the same voucher (rent, labour and similar entries
    # raised against it) are not that row, so they only keep
    # purchase_sale_detail_id; tagging them too would make has_one pick one at
    # random.
    def repoint_own_ledger_rows
      return unless table?('ledger_books') && column?('ledger_books', 'purchase_sale_detail_id')

      live    = column?('ledger_books', 'deleted_at') ? 'AND deleted_at IS NULL' : ''
      deposit = column?('ledger_books', 'sale_other_payment') ? 'AND COALESCE(sale_other_payment, 0) = 0' : ''
      own_ids = @conn.select_values(<<~SQL)
        SELECT MIN(id) FROM ledger_books
        WHERE purchase_sale_detail_id IS NOT NULL #{live} #{deposit}
        GROUP BY purchase_sale_detail_id
      SQL

      targets.each do |t|
        next unless column?('ledger_books', t[:fk])

        own_ids.each_slice(1000) do |ids|
          sql = <<~SQL
            UPDATE ledger_books lb
            JOIN #{q(t[:header_table])} n ON n.legacy_psd_id = lb.purchase_sale_detail_id
            SET lb.#{q(t[:fk])} = n.id
            WHERE lb.id IN (#{ids.join(', ')}) AND lb.#{q(t[:fk])} IS NULL
          SQL
          @report["ledger_books own row -> #{t[:header_table]}"] += @conn.exec_update(sql)
        end
      end
    end

    # Legacy "Add Deposit" rows name their voucher in sale_other_payment. Most
    # name a legacy voucher, but moc-base's dealer screens wrote split Sale ids
    # into the same column, so a number that is both a legacy sale voucher and
    # a split sale is settled by whose ledger the row is in, and left alone
    # (and reported) when that does not decide it.
    def map_deposits
      return unless column?('ledger_books', 'sale_other_payment') && column?('ledger_books', 'sale_deposit_id')
      return unless (sales = targets.find { |x| x[:header] == 'Sale' })

      rows = @conn.select_all(<<~SQL).to_a
        SELECT id, sys_user_id, purchase_sale_detail_id, sale_other_payment FROM ledger_books
        WHERE COALESCE(sale_other_payment, 0) <> 0 AND sale_deposit_id IS NULL
      SQL
      return if rows.empty?

      refs = rows.map { |r| r['sale_other_payment'].to_i }.uniq.join(', ')
      via_legacy = @conn.select_rows(<<~SQL).to_h { |sale_id, psd_id, party| [psd_id, [sale_id, party]] }
        SELECT n.id, n.legacy_psd_id, n.sys_user_id FROM #{q(sales[:header_table])} n
        WHERE n.legacy_psd_id IN (#{refs})
      SQL
      direct = @conn.select_rows(<<~SQL).to_h { |sale_id, party| [sale_id, party] }
        SELECT n.id, n.sys_user_id FROM #{q(sales[:header_table])} n
        WHERE n.id IN (#{refs}) AND n.legacy_psd_id IS NULL
      SQL

      rows.each do |row|
        ref   = row['sale_other_payment'].to_i
        party = row['sys_user_id']
        legacy_hit = via_legacy[ref]
        direct_hit = direct.key?(ref) ? [ref, direct[ref]] : nil

        sale_id =
          if legacy_hit && direct_hit
            legacy_mine = row['purchase_sale_detail_id'].to_i == ref || legacy_hit.last == party
            direct_mine = direct_hit.last == party
            legacy_mine == direct_mine ? nil : (legacy_mine ? legacy_hit.first : direct_hit.first)
          else
            (legacy_hit || direct_hit)&.first
          end

        if sale_id
          @conn.exec_update("UPDATE ledger_books SET sale_deposit_id = #{sale_id.to_i} WHERE id = #{row['id'].to_i}")
          @report['deposits mapped'] += 1
        else
          @report['deposits left unmapped'] += 1
          @notes << "ledger_books ##{row['id']}: deposit for #{ref} is ambiguous or names no sale; left for review"
        end
      end
    end

    # Every polymorphic pair in the schema (payments.paymentable_*,
    # expense_entries.expenseable_*, follow ups, links, contacts, stock logs,
    # attachments, PaperTrail versions ...) that names a legacy voucher or line
    # is pointed at its copy. Found from the schema rather than listed, because
    # tenant schemas differ.
    def rewire_polymorphics
      polymorphic_pairs.each do |table, type_col, id_col|
        targets.each do |t|
          [[LEGACY_HEADERS.classify, t[:header], t[:header_table], 'legacy_psd_id'],
           [LEGACY_LINES.classify, t[:line], t[:line_table], 'legacy_psi_id']].each do |old_type, new_type, new_table, map_col|
            sql = <<~SQL
              UPDATE #{q(table)} x
              JOIN #{q(new_table)} n ON n.#{q(map_col)} = x.#{q(id_col)}
              SET x.#{q(type_col)} = #{@conn.quote(new_type)}, x.#{q(id_col)} = n.id
              WHERE x.#{q(type_col)} = #{@conn.quote(old_type)}
            SQL
            changed = @conn.exec_update(sql)
            @report["#{table}.#{type_col}: #{old_type} -> #{new_type}"] += changed if changed.positive?
          end
        end
      end
    end

    # CASE mapping the legacy transaction_type to the target enum, by name.
    def kind_case(alias_name, kinds, target_enum)
      legacy = PurchaseSaleDetail.transaction_types
      whens  = kinds.map { |k| "WHEN #{legacy.fetch(k)} THEN #{target_enum.fetch(k)}" }.join(' ')
      "CASE #{alias_name}.transaction_type #{whens} END"
    end

    def legacy_type_ints(kinds)
      kinds.map { |k| PurchaseSaleDetail.transaction_types.fetch(k) }.join(', ')
    end

    def shared_columns(from, to)
      (@conn.columns(from).map(&:name) & @conn.columns(to).map(&:name)) - SKIP_COLUMNS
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
