# frozen_string_literal: true

# A list's search on its records' lines: the Product, Item and Line Item (item
# type) filters of the voucher and order lists, Ransack keys such as
# q[sale_items_product_id_eq] or q[order_items_product_id_in][]. Applied the
# way the legacy lists (pos/purchase_sale_details, pos/orders) applied them:
#
# * Each record is listed once. Left to Ransack, the keys join the line table,
#   so a voucher with the product on two lines came back twice, and the
#   footer totals counted it twice. #narrow keeps the records that have such a
#   line (id IN a subquery on the line table) and #rest is the query without
#   those keys, for Ransack to apply the others. The line and product tables'
#   default scopes (paranoia) apply to the subquery as they did to the join.
# * A record's lines are only the ones searched for: on the list's expanded
#   rows (#lines), in its reports and in its line figures (#narrow_lines), as
#   the legacy list's lines, eager-loaded through the filtered join, were. The
#   records' own figures (total bill, discount, paid) stay whole.
#
# Only the attributes in ATTRIBUTES with eq / in are handled; any other line
# key stays in #rest, and Ransack joins it as before. A list's filter form
# reads the selected values from params, not from the Ransack object, which no
# longer holds them.
class LineSearch
  # The attribute after "<lines>_", and how a line reads it: a record, or its
  # as_json hash in a PDF export's data (with product_id / item_id, and the
  # product's item_type_id, in it).
  ATTRIBUTES = {
    'product_id' => ->(line) { line.is_a?(Hash) ? line['product_id'] : line.product_id },
    'item_id' => ->(line) { line.is_a?(Hash) ? line['item_id'] : line.item_id },
    'product_item_type_id' => ->(line) { line.is_a?(Hash) ? line.dig('product', 'item_type_id') : line.product&.item_type_id }
  }.freeze
  PREDICATES = %w[eq in].freeze

  # rest: the query without the line keys. line_query: the line keys it took
  # (blank ones dropped), which rebuild this search elsewhere -- a PDF export's
  # template reads them from its extras.
  attr_reader :rest, :line_query

  # scope.ransack(query), with the line keys applied as #narrow does.
  def self.ransack(scope, query, lines)
    search = new(query, lines)
    search.narrow(scope).ransack(search.rest)
  end

  # query: the list's Ransack params (params[:q], or params[:d] on Archived).
  # lines: the line association's name (:sale_items, :order_items, ...).
  def initialize(query, lines)
    @lines      = lines.to_s
    @conditions = []
    @rest       = {}
    @line_query = {}
    query = query.to_unsafe_h if query.respond_to?(:to_unsafe_h)
    (query || {}).each do |key, value|
      attribute = line_attribute(key.to_s)
      next @rest[key.to_s] = value unless attribute

      # A multi-select submits a blank first; a blank filter is no filter.
      ids = Array(value).map(&:to_s).reject(&:blank?).map(&:to_i)
      next if ids.empty?

      @conditions << [attribute, ids]
      @line_query[key.to_s] = value
    end
  end

  def any?
    @conditions.any?
  end

  # The records of scope with a line the search asks for, one row each.
  def narrow(scope)
    relation = scope.all
    return relation unless any?

    reflection = line_reflection(relation.klass)
    relation.where(relation.klass.primary_key => narrow_lines(reflection.klass.all).select(reflection.foreign_key))
  end

  # A relation on the line table, kept to the lines the search asks for.
  def narrow_lines(lines)
    @conditions.reduce(lines.all) do |relation, (attribute, ids)|
      if attribute == 'product_item_type_id'
        relation.where(product_id: Product.where(item_type_id: ids).select(:id))
      else
        relation.where(attribute => ids)
      end
    end
  end

  # The records of relation with two figures of their searched lines, as
  # columns a CSV export's job keeps (it re-runs the SQL): searched_line_count
  # and searched_quantity. VoucherListColumns reads them for Items / Quantity.
  def with_line_figures(relation)
    relation   = relation.all
    klass      = relation.klass
    reflection = line_reflection(klass)
    line_table = reflection.klass.quoted_table_name
    lines      = narrow_lines(reflection.klass.all)
                 .where("#{line_table}.#{reflection.foreign_key} = #{klass.quoted_table_name}.#{klass.primary_key}")
    relation.select(klass.arel_table[Arel.star],
                    Arel.sql("(#{lines.select(Arel.sql('COUNT(*)')).to_sql}) AS searched_line_count"),
                    Arel.sql("(#{lines.select(Arel.sql("COALESCE(SUM(#{line_table}.quantity), 0)")).to_sql}) AS searched_quantity"))
  end

  # The lines of one record the search asks for; all of them when it asks for
  # none.
  def lines(record_lines)
    record_lines = record_lines.to_a
    return record_lines unless any?

    record_lines.select { |line| match?(line) }
  end

  def match?(line)
    @conditions.all? do |attribute, ids|
      value = ATTRIBUTES.fetch(attribute).call(line)
      !value.nil? && ids.include?(value.to_i)
    end
  end

  # What was searched for, for a report's head: "RG 59 COPPER, BNC COPPER".
  # nil without a line search.
  def label
    return unless any?

    @label ||= @conditions.map do |attribute, ids|
      model = { 'product_id' => Product, 'item_id' => Item, 'product_item_type_id' => ItemType }.fetch(attribute)
      titles = model.unscoped.where(id: ids).order(:title).pluck(:title).compact_blank
      titles.size > 3 ? "#{titles.first(3).join(', ')} +#{titles.size - 3} more" : titles.join(', ')
    end.compact_blank.join(' · ')
  end

  private

  def line_reflection(klass)
    klass.reflect_on_association(@lines.to_sym) ||
      raise(ArgumentError, "#{klass} has no #{@lines} association")
  end

  def line_attribute(key)
    prefix = "#{@lines}_"
    return unless key.start_with?(prefix)

    name      = key.delete_prefix(prefix)
    predicate = PREDICATES.find { |p| name.end_with?("_#{p}") }
    return unless predicate

    attribute = name.delete_suffix("_#{predicate}")
    attribute if ATTRIBUTES.key?(attribute)
  end
end
