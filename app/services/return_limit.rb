# frozen_string_literal: true

# How much of each product (or item) a return may still take back: what the
# party was sold -- on a purchase return, what was bought from them -- less
# what has come back since.
#
# Out: the lines of the party's live sales / outwards (purchases / inwards on
# the purchase side), the kinds SerialStock counts. A sale deal moves no
# goods and does not count.
#
# Back, each taking from what is left:
#   * the party's other returns of this side (sale_returns / purchase_returns);
#   * a return line on one of their invoices (purchase_sale_type Return_type,
#     an exchange) and a return-kind invoice still in sales / purchases;
#   * a Damage of the same direction: a customer's damaged goods are credited
#     and written off, a supplier's go back to them.
# Archived vouchers drop out (acts_as_paranoid), and so does the return being
# edited (except_id): its lines are what the form is saving.
#
# A return made from an invoice (sale_id / purchase_id, new?return_id=) is
# held to that invoice as well: what the invoice carried, less what returns
# and damages against it took back. A product the invoice did not carry is
# held to the party alone, so one return can still take back goods of the
# party's other invoices.
#
# A purchase return is also held to stock: saving it takes its quantity out
# of the product's (or item's) stock (PurchaseReturnItem#create_item_stock),
# so it cannot send back more than is there -- 452 in stock, 500 bought on
# the invoice: 452. The return being edited adds back what it holds as saved,
# which left stock when it was saved. Not on a tenant that keeps no stock
# (STOCKLESS_SYS_TYPES), nor on the sale side, which takes stock in. With two
# or more branches it is the return's branch's stock (branch_id:).
#
# A Damage is held the same way as a return of its direction: a customer's
# damaged goods to what they were sold less what came back, a supplier's to
# what was bought from them less what went back, and to stock, which a
# supplier damage takes out (SettlementItem). It counts against the returns
# and the returns against it. Pass the settlement's direction:
#   ReturnLimit.new(Settlement, direction: 'sale', sys_user_id: 12)
#
# The tightest of these wins. A return with no party yet is held to its
# invoice and stock alone.
#
#   ReturnLimit.new(SaleReturn, sys_user_id: 12, source_id: 54397, except_id: 50)
#              .for([[:product_id, 646]])
#   # => { [:product_id, 646] => #<Limit out=32.0 back=0.0 ...> }, #returnable 32.0
class ReturnLimit
  # A line's key: [:product_id, id], or [:item_id, id] for an item line.
  KEY_COLUMNS = %i[product_id item_id].freeze
  # Quantities are floats; a hair over is not over.
  EPSILON = 1e-6
  # Tenants whose stock figures are not kept: the sale form sells past zero
  # there (billing_totals.js, set_sale's stockless list), and a purchase
  # return is not held to stock either.
  STOCKLESS_SYS_TYPES = %w[batha FastFood Factory SaleMan OilStation].freeze

  # own:    the model of the voucher being checked: a return, or a Settlement
  #         (a Damage), whose own row an edit leaves out of what came back
  # action: what that voucher does with the goods, as a message says it
  Side = Struct.new(:invoice, :out_kinds, :back_kinds, :source_key, :direction, :verb, :preposition,
                    :own, :action, keyword_init: true) do
    def invoice_class
      invoice.constantize
    end

    def returns_class
      "#{invoice}Return".constantize
    end

    def own_class
      own.constantize
    end

    def damage?
      own == 'Settlement'
    end

    # SaleItem / PurchaseItem, SaleReturnItem / PurchaseReturnItem, SettlementItem.
    def lines_of(klass)
      "#{klass.name}Item".constantize
    end
  end

  SALE_SIDE = { invoice: 'Sale', out_kinds: %w[Sale OutWard], back_kinds: %w[SaleReturn OutWardReturn],
                source_key: :sale_id, direction: 'sale', verb: 'sold', preposition: 'to' }.freeze
  PURCHASE_SIDE = { invoice: 'Purchase', out_kinds: %w[Purchase InWard], back_kinds: %w[PurchaseReturn InwardReturn],
                    source_key: :purchase_id, direction: 'purchase', verb: 'bought', preposition: 'from' }.freeze
  SIDES = {
    'SaleReturn' => Side.new(**SALE_SIDE, own: 'SaleReturn', action: 'returned'),
    'PurchaseReturn' => Side.new(**PURCHASE_SIDE, own: 'PurchaseReturn', action: 'returned'),
    'Settlement:sale' => Side.new(**SALE_SIDE, own: 'Settlement', action: 'claimed damaged'),
    'Settlement:purchase' => Side.new(**PURCHASE_SIDE, own: 'Settlement', action: 'claimed damaged')
  }.freeze

  # What one key may still be returned, and the figures behind it.
  #   out:     sold / bought (to the party, or on the invoice); for stock,
  #            what is in stock for this return
  #   back:    taken back since, damages included
  #   damaged: the part of back that was a Damage
  #   invoice: the invoice's id when the invoice is what holds it, else nil
  #   invoice_code: that invoice's voucher code, when it has one
  #   stock:   true when stock is what holds it
  Limit = Struct.new(:out, :back, :damaged, :invoice, :invoice_code, :side, :party_name, :stock,
                     keyword_init: true) do
    def returnable
      [out - back, 0.0].max.round(4)
    end

    # "5 sold to Ali, 2 returned already" / "2 sold on sale #54397" /
    # "452 in stock".
    def basis
      return "#{ReturnLimit.qty(returnable)} in stock" if stock

      text = "#{ReturnLimit.qty(out)} #{side.verb} #{where}"
      return text unless back > EPSILON

      taken = damaged > EPSILON ? 'returned or claimed damaged' : 'returned'
      "#{text}, #{ReturnLimit.qty(back)} #{taken} already"
    end

    # The error for returning +quantity+ of +title+ past this limit.
    def refusal(title, quantity)
      if stock
        return "#{title}: none in stock, so none can be #{side.action}" if returnable <= EPSILON

        return "#{title}: only #{ReturnLimit.qty(returnable)} in stock, not #{ReturnLimit.qty(quantity)}"
      end

      if out <= EPSILON
        "#{title}: none #{side.verb} #{where}, so none can be #{side.action}"
      elsif returnable <= EPSILON
        "#{title}: nothing left to #{side.damage? ? 'claim damaged' : 'return'} (#{basis})"
      else
        "#{title}: only #{ReturnLimit.qty(returnable)} can be #{side.action}, not #{ReturnLimit.qty(quantity)} (#{basis})"
      end
    end

    def as_json(*)
      { returnable: returnable, out: out, back: back, damaged: damaged, invoice: invoice, basis: basis, where: where,
        stock: stock ? true : false }
    end

    # "to Ali" / "on sale SI-0001" (else "#54397") / "in stock".
    def where
      return 'in stock' if stock

      invoice ? "on #{side.invoice.downcase} #{invoice_code.presence || "##{invoice}"}" : "#{side.preposition} #{party_name.presence || 'this party'}"
    end
  end

  # The side of a return class, or of a Settlement in +direction+.
  def self.side(return_class, direction = nil)
    SIDES.fetch(return_class.to_s == 'Settlement' ? "Settlement:#{direction}" : return_class.to_s)
  end

  def self.side_of(record)
    side(record.class, record.try(:direction))
  end

  def self.key_of(line)
    key_for(line.product_id, line.item_id)
  end

  def self.key_for(product_id, item_id)
    if product_id.present?
      [:product_id, product_id.to_i]
    elsif item_id.present?
      [:item_id, item_id.to_i]
    end
  end

  # "product_id:12" <-> [:product_id, 12], for the form's lookups.
  def self.key_param(key)
    key.join(':')
  end

  def self.parse_key(text)
    column, id = text.to_s.split(':', 2)
    column = column.to_s.to_sym
    [column, id.to_i] if KEY_COLUMNS.include?(column) && id.to_i.positive?
  end

  # 3 / 2.5, as a quantity reads in a message.
  def self.qty(number)
    number = number.to_f.round(2)
    (number % 1).zero? ? number.to_i.to_s : number.to_s
  end

  # { key => quantity } a saved return holds, keyed as #for is.
  def self.held(record)
    held = Hash.new(0.0)
    return held unless record&.persisted?

    lines = side_of(record).lines_of(record.class)
    lines.where(record.class.name.foreign_key => record.id).pluck(:product_id, :item_id, :quantity)
         .each do |product_id, item_id, quantity|
      key = key_for(product_id, item_id)
      held[key] += quantity.to_f if key
    end
    held
  end

  def initialize(return_class, sys_user_id:, source_id: nil, except_id: nil, direction: nil, branch_id: nil)
    @side = self.class.side(return_class, direction)
    @sys_user_id = sys_user_id.presence&.to_i
    @source_id = source_id.presence&.to_i
    @except_id = except_id.presence&.to_i
    @branch_id = branch_id.presence&.to_i if Branch.multiple?
  end

  # { key => Limit } for each key: the tightest of the party's, for a product
  # the invoice carried the invoice's, and on a purchase return the stock's.
  # A key nothing holds (a sale return with no party yet) is left out.
  def for(keys)
    keys = keys.compact.uniq
    return {} if keys.empty?

    party = @sys_user_id ? tally(keys, invoices.where(sys_user_id: @sys_user_id), returns.where(sys_user_id: @sys_user_id),
                                 damages.where(sys_user_id: @sys_user_id)) : {}
    on_invoice = @source_id ? tally(keys, invoices.where(id: @source_id),
                                    returns.where(@side.source_key => @source_id),
                                    damages.where(@side.source_key => @source_id)) : {}
    in_stock = held_to_stock? ? stock_left(keys) : {}
    party_name = SysUser.unscoped.where(id: @sys_user_id).pick(:name) if @sys_user_id
    invoice_code = source_code if on_invoice.any?

    keys.each_with_object({}) do |key, out|
      options = []
      options << Limit.new(**party[key], invoice: nil, side: @side, party_name: party_name) if party[key]
      own = on_invoice[key]
      options << Limit.new(**own, invoice: @source_id, invoice_code: invoice_code, side: @side,
                           party_name: party_name) if own && own[:out] > EPSILON
      if in_stock.key?(key)
        options << Limit.new(out: in_stock[key], back: 0.0, damaged: 0.0, invoice: nil, side: @side, stock: true)
      end
      out[key] = options.min_by(&:returnable) if options.any?
    end
  end

  # The keys a Damage against this party can name: those the invoice carried
  # when one is given, else those the party was sold (bought from them, on the
  # purchase side). Only goods that went out count -- not an exchange line
  # (Return_type) nor a return-kind invoice. nil with neither: nothing narrows.
  def carried_keys
    return unless @source_id || @sys_user_id

    invoice = @side.invoice_class
    lines = @side.lines_of(invoice)
    scope = invoice.where(kind: @side.out_kinds)
    scope = @source_id ? scope.where(id: @source_id) : scope.where(sys_user_id: @sys_user_id)
    return_type = lines.purchase_sale_types.fetch('Return_type')
    lines.joins(invoice.name.underscore.to_sym).merge(scope)
         .where("COALESCE(#{lines.quoted_table_name}.purchase_sale_type, 0) <> ?", return_type)
         .distinct.pluck(:product_id, :item_id)
         .filter_map { |product_id, item_id| self.class.key_for(product_id, item_id) }.uniq
  end

  private

  def held_to_stock?
    @side.direction == 'purchase' && STOCKLESS_SYS_TYPES.exclude?(PosSetting.first&.sys_type.to_s)
  end

  # { key => quantity } this purchase return may take out of stock: the
  # product's (or item's) stock now, plus what the return being edited holds
  # as saved. An archived return holds nothing: it gave its stock back.
  def stock_left(keys)
    held = @except_id ? self.class.held(edited_in_branch) : Hash.new(0.0)
    stock = {}
    keys.group_by(&:first).each do |column, group|
      klass = column == :product_id ? Product : Item
      BranchStock.quantities(klass, group.map(&:last), (@branch_id && [@branch_id])).each do |id, amount|
        stock[[column, id]] = amount.to_f
      end
    end
    keys.index_with { |key| stock.fetch(key, 0.0) + held[key] }
  end

  # The return being edited, when what it holds left this branch's stock:
  # one saved in another branch gave none of this branch's.
  def edited_in_branch
    edited = @side.own_class.find_by(id: @except_id)
    return edited unless @branch_id && edited.respond_to?(:branch_id)

    edited if Branch.same?(edited.branch_id, @branch_id)
  end

  # The source invoice's code, nil without one (or on a tenant whose table has
  # no code column yet).
  def source_code
    klass = @side.invoice_class
    klass.unscoped.where(id: @source_id).pick(:code).presence if klass.column_names.include?('code')
  end

  def invoices
    @side.invoice_class.where(kind: @side.out_kinds + @side.back_kinds)
  end

  # The voucher being edited (except_id) is left out of whichever of these
  # it sits in.
  def returns
    scope = @side.returns_class.all
    @except_id && !@side.damage? ? scope.where.not(id: @except_id) : scope
  end

  def damages
    scope = Settlement.where(direction: @side.direction, kind: 'Damage')
    @except_id && @side.damage? ? scope.where.not(id: @except_id) : scope
  end

  # { key => { out:, back:, damaged: } } over the vouchers of the three scopes.
  def tally(keys, invoice_scope, return_scope, damage_scope)
    totals = keys.index_with { { out: 0.0, back: 0.0, damaged: 0.0 } }
    add = ->(key, field, amount) { totals[key][field] += amount.to_f }

    keys.group_by(&:first).each do |column, group|
      ids = group.map(&:last)
      sums(invoice_scope, column, ids, invoice_sums_sql).each do |id, out, back|
        add.call([column, id], :out, out)
        add.call([column, id], :back, back)
      end
      sums(return_scope, column, ids).each { |id, back| add.call([column, id], :back, back) }
      sums(damage_scope, column, ids).each do |id, damaged|
        add.call([column, id], :back, damaged)
        add.call([column, id], :damaged, damaged)
      end
    end
    totals
  end

  # [[id, *sums]] over the lines of the vouchers in +header_scope+, by
  # +column+: the quantity, or what +sums_sql+ (given the quoted line table)
  # selects. A line counts under its product; only a line with no product
  # counts under its item, as key_of keys the return's own lines.
  def sums(header_scope, column, ids, sums_sql = nil)
    header = header_scope.klass
    lines = @side.lines_of(header)
    table = lines.quoted_table_name
    selects = sums_sql ? sums_sql.call(table) : ["SUM(#{table}.quantity)"]
    scope = lines.joins(header.name.underscore.to_sym).merge(header_scope).where(column => ids)
    scope = scope.where(product_id: nil) if column == :item_id
    scope.group("#{table}.#{column}").pluck(Arel.sql("#{table}.#{column}"), *selects.map { |sql| Arel.sql(sql) })
  end

  # Out and back of an invoice's lines: out on a sale / outward (purchase /
  # inward), back on a return-kind invoice or a Return_type line.
  def invoice_sums_sql
    invoice = @side.invoice_class
    back_kinds = @side.back_kinds.map { |kind| invoice.kinds.fetch(kind) }.join(', ')
    return_type = @side.lines_of(invoice).purchase_sale_types.fetch('Return_type')
    lambda do |table|
      back = "(#{invoice.quoted_table_name}.kind IN (#{back_kinds}) " \
             "OR COALESCE(#{table}.purchase_sale_type, 0) = #{return_type})"
      ["SUM(CASE WHEN #{back} THEN 0 ELSE #{table}.quantity END)",
       "SUM(CASE WHEN #{back} THEN #{table}.quantity ELSE 0 END)"]
    end
  end
end
