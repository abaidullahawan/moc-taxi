# frozen_string_literal: true

module OrderSplit
  # Copies the legacy orders (orders + order_items) into the split tables:
  # sale and outward orders into sale_orders / sale_order_items, purchase and
  # inward orders into purchase_orders / purchase_order_items.
  #
  # Rows keep their ids (and record them in legacy_order_id /
  # legacy_order_item_id). Every order lands on exactly one side, so no two
  # copies can want the same id, and the migration started each new table's
  # ids above the legacy ones. Keeping them means nothing that names an order
  # by id has to change: an invoice's order_id, a printed "Booking #", the
  # public QR link. What does change is which table an id is looked up in, so:
  #
  #   * ledger_books and property_plans, which can name either side, get the
  #     side's own column (sale_order_id / purchase_order_id);
  #   * every polymorphic pair naming an Order or OrderItem (payments, links,
  #     remarks, follow ups, attachments, versions ...) is re-typed.
  #
  # Plain SQL, so no callback runs (payments, ledger rows and QR links were all
  # made when the legacy order was saved). The legacy rows are left untouched.
  # Every step skips what an earlier run did; a tenant runs in one transaction
  # (dry_run rolls it back). Run VoucherSplit::Backfill first: invoices keep
  # their order_id, and OrderSplit::Verify compares orders over the copied
  # invoices.
  class Backfill
    LEGACY_HEADERS = 'orders'
    LEGACY_LINES   = 'order_items'

    SIDES = [
      { header: 'SaleOrder',     line: 'SaleOrderItem',     fk: 'sale_order_id',     types: %w[Sale Outward] },
      { header: 'PurchaseOrder', line: 'PurchaseOrderItem', fk: 'purchase_order_id', types: %w[Purchase Inward] }
    ].freeze

    # Tables that can name an order of either side.
    LINKED_TABLES = %w[ledger_books property_plans].freeze

    SKIP_COLUMNS = %w[id order_id legacy_order_id legacy_order_item_id].freeze

    def initialize(connection: ApplicationRecord.connection)
      @conn   = connection
      @report = Hash.new { |h, k| h[k] = 0 }
      @notes  = []
    end

    def run(dry_run: false)
      unless table?(LEGACY_HEADERS) && table?(LEGACY_LINES)
        @notes << 'no legacy order tables; nothing to do'
        return summary
      end

      @conn.transaction do
        sides.each { |side| copy_headers(side) }
        sides.each { |side| copy_lines(side) }
        sides.each { |side| link_tables(side) }
        retype_polymorphics
        raise ActiveRecord::Rollback if dry_run
      end
      summary
    end

    def summary
      { counts: @report.to_h, notes: @notes }
    end

    # The sides this tenant can take: both of a side's tables must exist.
    def sides
      @sides ||= SIDES.filter_map do |side|
        header = side[:header].constantize
        line   = side[:line].constantize
        if table?(header.table_name) && table?(line.table_name)
          side.merge(header_table: header.table_name, line_table: line.table_name,
                     type_ints: side[:types].map { |t| Order.transaction_types.fetch(t) })
        else
          @notes << "#{header.table_name}: missing table, skipped"
          nil
        end
      end
    end

    private

    def copy_headers(side)
      cols = shared_columns(LEGACY_HEADERS, side[:header_table])
      sql = <<~SQL
        INSERT INTO #{q(side[:header_table])} (id, #{list(cols)}, legacy_order_id)
        SELECT o.id, #{list(cols, 'o')}, o.id
        FROM #{q(LEGACY_HEADERS)} o
        WHERE o.transaction_type IN (#{side[:type_ints].join(', ')})
          AND NOT EXISTS (SELECT 1 FROM #{q(side[:header_table])} n WHERE n.legacy_order_id = o.id)
      SQL
      @report["#{side[:header_table]} copied"] += @conn.exec_update(sql)
    end

    def copy_lines(side)
      cols = shared_columns(LEGACY_LINES, side[:line_table])
      sql = <<~SQL
        INSERT INTO #{q(side[:line_table])} (id, #{list(cols)}, #{q(side[:fk])}, legacy_order_item_id)
        SELECT i.id, #{list(cols, 'i')}, n.id, i.id
        FROM #{q(LEGACY_LINES)} i
        JOIN #{q(side[:header_table])} n ON n.legacy_order_id = i.order_id
        WHERE NOT EXISTS (SELECT 1 FROM #{q(side[:line_table])} l WHERE l.legacy_order_item_id = i.id)
      SQL
      @report["#{side[:line_table]} copied"] += @conn.exec_update(sql)
    end

    # Every row naming one of the side's orders by order_id gets the side's
    # column too, as many rows as named it (a ledger row booking the advance,
    # a payment plan), exactly as the legacy has_one / has_many read them.
    def link_tables(side)
      LINKED_TABLES.each do |table|
        next unless column?(table, 'order_id') && column?(table, side[:fk])

        sql = <<~SQL
          UPDATE #{q(table)} x
          JOIN #{q(side[:header_table])} n ON n.legacy_order_id = x.order_id
          SET x.#{q(side[:fk])} = n.id
          WHERE x.#{q(side[:fk])} IS NULL
        SQL
        @report["#{table} -> #{side[:header_table]}"] += @conn.exec_update(sql)
      end
    end

    def retype_polymorphics
      TenantSchema.polymorphic_pairs(@conn).each do |table, type_col, id_col|
        sides.each do |side|
          [['Order', side[:header], side[:header_table], 'legacy_order_id'],
           ['OrderItem', side[:line], side[:line_table], 'legacy_order_item_id']].each do |old_type, new_type, new_table, map_col|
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

    def shared_columns(from, to)
      (@conn.columns(from).map(&:name) & @conn.columns(to).map(&:name)) - SKIP_COLUMNS
    end

    def list(cols, alias_name = nil)
      cols.map { |c| alias_name ? "#{alias_name}.#{q(c)}" : q(c) }.join(', ')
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
