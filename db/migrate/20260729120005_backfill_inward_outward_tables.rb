# Copies the four inward/outward documents out of the shared `orders` and
# `purchase_sale_details` tables into their own tables, preserving ids.
#
# The source rows are NEVER deleted -- they stay behind as a frozen snapshot so
# the migration is reconcilable and reversible. After this runs the new tables
# are authoritative: every controller reads and writes them, and nothing writes
# the copied-from rows again.
#
# `payments` is the one shared table that is mutated rather than copied: its
# polymorphic `paymentable_type` is repointed, because a payment can only belong
# to one owner. `down` puts it back.
class BackfillInwardOutwardTables < ActiveRecord::Migration[6.1]
  # orders.transaction_type            => %i[Purchase Sale Inward Outward]
  ORDER_INWARD  = 2
  ORDER_OUTWARD = 3
  # purchase_sale_details.transaction_type =>
  #   %i[Purchase Sale SaleReturn PurchaseReturn InWard OutWard ...]
  CS_INWARD  = 4
  CS_OUTWARD = 5

  BATCH_SIZE = 5_000

  def up
    backfill_order_inwards
    backfill_order_outwards
    backfill_cold_storage_inwards
    backfill_cold_storage_outwards
    repoint_ledger_books
    repoint_salary_details
    repoint_payments
  end

  def down
    restore_payments
    %w[
      order_inward_items order_inwards
      order_outward_items order_outwards
      cold_storage_inward_items cold_storage_inwards
      cold_storage_outward_items cold_storage_outwards
    ].each { |table| execute "DELETE FROM #{table}" }

    %w[order_inward_id order_outward_id cold_storage_inward_id cold_storage_outward_id].each do |ref|
      execute "UPDATE ledger_books SET #{ref} = NULL WHERE #{ref} IS NOT NULL"
    end
    %w[cold_storage_inward_id cold_storage_outward_id].each do |ref|
      execute "UPDATE salary_details SET #{ref} = NULL WHERE #{ref} IS NOT NULL"
    end
  end

  private

  # The size_N columns are VARCHAR holding numbers, and carry junk in a handful
  # of rows (' 1', 'NaN'). Anything that is not a plain number becomes NULL
  # rather than silently casting to 0.
  def numeric(column, type = 'DECIMAL(15,2)')
    <<~SQL.squish
      CASE WHEN TRIM(#{column}) REGEXP '^-?[0-9]+([.][0-9]+)?$'
           THEN CAST(TRIM(#{column}) AS #{type}) END
    SQL
  end

  def integer(column)
    numeric(column, 'SIGNED')
  end

  # --- headers / items -----------------------------------------------------

  def backfill_order_inwards
    insert_batched(
      into: 'order_inwards',
      columns: order_header_columns,
      select: order_header_select,
      from: 'orders',
      where: "orders.transaction_type = #{ORDER_INWARD}",
      id_source: 'orders.id'
    )

    insert_batched(
      into: 'order_inward_items',
      columns: order_item_columns('order_inward_id'),
      # Inward rows always carried the stock in `quantity`; `comment` was empty.
      select: order_item_select(quantity: 'oi.quantity'),
      from: 'order_items oi JOIN orders o ON o.id = oi.order_id',
      where: "o.transaction_type = #{ORDER_INWARD}",
      id_source: 'oi.id'
    )
  end

  def backfill_order_outwards
    insert_batched(
      into: 'order_outwards',
      columns: order_header_columns,
      select: order_header_select,
      from: 'orders',
      where: "orders.transaction_type = #{ORDER_OUTWARD}",
      id_source: 'orders.id'
    )

    insert_batched(
      into: 'order_outward_items',
      columns: order_item_columns('order_outward_id'),
      # Outward rows stored the quantity in the TEXT `comment` column and left
      # `quantity` NULL. This is the point where that gets undone.
      select: order_item_select(quantity: numeric('oi.comment')),
      from: 'order_items oi JOIN orders o ON o.id = oi.order_id',
      where: "o.transaction_type = #{ORDER_OUTWARD}",
      id_source: 'oi.id'
    )
  end

  def backfill_cold_storage_inwards
    insert_batched(
      into: 'cold_storage_inwards',
      columns: cold_storage_header_columns('order_inward_id'),
      select: cold_storage_header_select,
      from: 'purchase_sale_details',
      where: "purchase_sale_details.transaction_type = #{CS_INWARD}",
      id_source: 'purchase_sale_details.id'
    )

    columns = %w[
      id cold_storage_inward_id product_id item_id
      marka builty_no vehicle_no challan_no stock_qty room_no rack_no
      billing_days billing_months total_mazdoori
    ] + cold_storage_item_tail_columns

    select = [
      'psi.id', 'psi.purchase_sale_detail_id', 'psi.product_id', 'psi.item_id',
      'psi.size_13', 'psi.size_12', 'psi.size_11', 'psi.size_10',
      numeric('psi.size_9'), 'psi.size_8', 'psi.size_7',
      integer('psi.size_5'), integer('psi.size_4'), numeric('psi.size_2')
    ] + cold_storage_item_tail_select

    insert_batched(
      into: 'cold_storage_inward_items',
      columns: columns,
      select: select,
      from: 'purchase_sale_items psi JOIN purchase_sale_details psd ON psd.id = psi.purchase_sale_detail_id',
      where: "psd.transaction_type = #{CS_INWARD}",
      id_source: 'psi.id'
    )
  end

  def backfill_cold_storage_outwards
    insert_batched(
      into: 'cold_storage_outwards',
      columns: cold_storage_header_columns('order_outward_id'),
      select: cold_storage_header_select,
      from: 'purchase_sale_details',
      where: "purchase_sale_details.transaction_type = #{CS_OUTWARD}",
      id_source: 'purchase_sale_details.id'
    )

    columns = %w[
      id cold_storage_outward_id product_id item_id
      marka challan_no stock_qty room_no rack_no
      remaining_qty billing_days total_qty
    ] + cold_storage_item_tail_columns

    select = [
      'psi.id', 'psi.purchase_sale_detail_id', 'psi.product_id', 'psi.item_id',
      'psi.size_13', 'psi.size_10',
      numeric('psi.size_9'), 'psi.size_8', 'psi.size_7',
      numeric('psi.size_6'), integer('psi.size_5'), numeric('psi.size_4')
    ] + cold_storage_item_tail_select

    insert_batched(
      into: 'cold_storage_outward_items',
      columns: columns,
      select: select,
      from: 'purchase_sale_items psi JOIN purchase_sale_details psd ON psd.id = psi.purchase_sale_detail_id',
      where: "psd.transaction_type = #{CS_OUTWARD}",
      id_source: 'psi.id'
    )
  end

  # --- column lists --------------------------------------------------------

  def order_header_columns
    %w[
      id sys_user_id account_id voucher_id total_bill amount discount_price
      status comment external_comments carriage loading with_gst
      payment_method bank_detail guid legacy_id created_at updated_at
    ]
  end

  def order_header_select
    %w[
      orders.id orders.sys_user_id orders.account_id orders.voucher_id
      orders.total_bill orders.amount orders.discount_price orders.status
      orders.comment orders.external_comments orders.carriage orders.loading
      orders.with_gst orders.payment_method orders.bank_detail orders.guid
      orders.id orders.created_at orders.updated_at
    ]
  end

  def order_item_columns(parent)
    %W[
      id #{parent} product_id item_id quantity marka builty_no vehicle_no
      challan_no cost_price sale_price total_cost_price total_sale_price
      status comment legacy_id created_at updated_at
    ]
  end

  def order_item_select(quantity:)
    [
      'oi.id', 'oi.order_id', 'oi.product_id', 'oi.item_id', quantity,
      'oi.marka', 'oi.builty_no', 'oi.vehicle_no', 'oi.challan_no',
      'oi.cost_price', 'oi.sale_price', 'oi.total_cost_price', 'oi.total_sale_price',
      'oi.status',
      # `comment` held the quantity on outward rows and was empty on inward
      # rows, so nothing of value is lost by clearing it here.
      'NULL',
      'oi.id', 'oi.created_at', 'oi.updated_at'
    ]
  end

  def cold_storage_header_columns(order_ref)
    %W[
      id sys_user_id account_id #{order_ref} staff_id voucher_id total_bill
      amount discount_price status comment external_comments carriage loading
      with_gst payment_method bank_detail guid bill_no user_name destination
      l_c g_d g_d_type g_d_date dispatched_to despatch_date job_no reference_no
      company_name party_rent labour remaining_balance legacy_id
      created_at updated_at
    ]
  end

  def cold_storage_header_select
    prefix = 'purchase_sale_details'
    %w[
      id sys_user_id account_id order_id staff_id voucher_id total_bill
      amount discount_price status comment external_comments carriage loading
      with_gst payment_method bank_detail guid bill_no user_name destination
      l_c g_d g_d_type g_d_date dispatched_to despatch_date job_no reference_no
      company_name party_rent labour remaining_balance id
      created_at updated_at
    ].map { |column| "#{prefix}.#{column}" }
  end

  def cold_storage_item_tail_columns
    %w[
      quantity cost_price sale_price total_cost_price total_sale_price
      inward_date closed_date rent_pandri panelty_pandri total_pandri_bill
      thakadar_mazdoori balance_qty gst gst_amount discount_price status
      comment legacy_id created_at updated_at
    ]
  end

  def cold_storage_item_tail_select
    %w[
      quantity cost_price sale_price total_cost_price total_sale_price
      inward_date closed_date rent_pandri panelty_pandri total_pandri_bill
      thakadar_mazdoori balance_qty gst gst_amount discount_price status
      comment id created_at updated_at
    ].map { |column| "psi.#{column}" }
  end

  # --- dependents ----------------------------------------------------------

  def repoint_ledger_books
    update_batched(
      'ledger_books',
      "ledger_books.order_inward_id = ledger_books.order_id",
      "JOIN orders o ON o.id = ledger_books.order_id AND o.transaction_type = #{ORDER_INWARD}"
    )
    update_batched(
      'ledger_books',
      "ledger_books.order_outward_id = ledger_books.order_id",
      "JOIN orders o ON o.id = ledger_books.order_id AND o.transaction_type = #{ORDER_OUTWARD}"
    )
    update_batched(
      'ledger_books',
      "ledger_books.cold_storage_inward_id = ledger_books.purchase_sale_detail_id",
      "JOIN purchase_sale_details d ON d.id = ledger_books.purchase_sale_detail_id AND d.transaction_type = #{CS_INWARD}"
    )
    update_batched(
      'ledger_books',
      "ledger_books.cold_storage_outward_id = ledger_books.purchase_sale_detail_id",
      "JOIN purchase_sale_details d ON d.id = ledger_books.purchase_sale_detail_id AND d.transaction_type = #{CS_OUTWARD}"
    )
  end

  def repoint_salary_details
    update_batched(
      'salary_details',
      "salary_details.cold_storage_inward_id = salary_details.purchase_sale_detail_id",
      "JOIN purchase_sale_details d ON d.id = salary_details.purchase_sale_detail_id AND d.transaction_type = #{CS_INWARD}"
    )
    update_batched(
      'salary_details',
      "salary_details.cold_storage_outward_id = salary_details.purchase_sale_detail_id",
      "JOIN purchase_sale_details d ON d.id = salary_details.purchase_sale_detail_id AND d.transaction_type = #{CS_OUTWARD}"
    )
  end

  def repoint_payments
    payment_type_map.each do |new_type, (source_table, source_type, old_type)|
      update_batched(
        'payments',
        "payments.paymentable_type = '#{new_type}'",
        "JOIN #{source_table} s ON s.id = payments.paymentable_id AND s.transaction_type = #{source_type}",
        "payments.paymentable_type = '#{old_type}'"
      )
    end
  end

  def restore_payments
    payment_type_map.each do |new_type, (_source_table, _source_type, old_type)|
      update_batched(
        'payments',
        "payments.paymentable_type = '#{old_type}'",
        nil,
        "payments.paymentable_type = '#{new_type}'"
      )
    end
  end

  def payment_type_map
    {
      'OrderInward' => ['orders', ORDER_INWARD, 'Order'],
      'OrderOutward' => ['orders', ORDER_OUTWARD, 'Order'],
      'ColdStorageInward' => ['purchase_sale_details', CS_INWARD, 'PurchaseSaleDetail'],
      'ColdStorageOutward' => ['purchase_sale_details', CS_OUTWARD, 'PurchaseSaleDetail']
    }
  end

  # --- batching ------------------------------------------------------------
  #
  # These tables run to tens of thousands of rows per tenant, so every write is
  # chunked by primary key. A single unbatched UPDATE on payments/ledger_books
  # holds locks for far too long on a live tenant.

  def insert_batched(into:, columns:, select:, from:, where:, id_source:)
    each_batch(id_source, from, where) do |lower, upper|
      execute <<~SQL.squish
        INSERT INTO #{into} (#{columns.join(', ')})
        SELECT #{select.join(', ')}
        FROM #{from}
        WHERE #{where} AND #{id_source} >= #{lower} AND #{id_source} <= #{upper}
      SQL
    end
  end

  def update_batched(table, assignment, join = nil, where = nil)
    conditions = [join ? '1 = 1' : nil, where].compact
    conditions << '1 = 1' if conditions.empty?
    predicate = conditions.join(' AND ')
    id_source = "#{table}.id"
    from = "#{table} #{join}".strip

    each_batch(id_source, from, predicate) do |lower, upper|
      execute <<~SQL.squish
        UPDATE #{from}
        SET #{assignment}
        WHERE #{predicate} AND #{id_source} >= #{lower} AND #{id_source} <= #{upper}
      SQL
    end
  end

  def each_batch(id_source, from, where)
    bounds = select_one("SELECT MIN(#{id_source}) AS lo, MAX(#{id_source}) AS hi FROM #{from} WHERE #{where}")
    return if bounds.nil? || bounds['lo'].nil?

    lower = bounds['lo'].to_i
    limit = bounds['hi'].to_i
    while lower <= limit
      upper = lower + BATCH_SIZE - 1
      yield(lower, upper)
      lower = upper + 1
    end
  end
end
