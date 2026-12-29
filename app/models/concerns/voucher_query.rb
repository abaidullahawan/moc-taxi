# frozen_string_literal: true

# Reads the split voucher tables by the legacy purchase_sale_details
# transaction_type names, so a report that used to ask PurchaseSaleDetail for
# its "Sale" or "Purchase" vouchers asks the same question of the new tables:
#
#   legacy transaction_type             table             kind
#   Purchase, InWard                    purchases         the same name
#   PurchaseReturn, InwardReturn        purchase_returns
#   Sale, OutWard, ReSaleDeal,          sales
#   NewSaleDeal
#   SaleReturn, OutWardReturn           sale_returns
#
# A line is asked for by its invoice's type too (a SaleItem's kind is its
# Sale's kind). The legacy line type (purchase_sale_items.transaction_type)
# only had Purchase / Sale / SaleReturn / PurchaseReturn and was left blank on
# every other invoice, so `PurchaseSaleItem.where(transaction_type: 'Sale')`
# means `SaleItem.where(kind: 'Sale')`.
#
# A question about one type is one relation, and callers use the model
# directly (Sale.where(kind: 'Sale')). This module is for the questions that
# span tables:
#
#   VoucherQuery.headers('Sale', 'SaleReturn')       # => [Sale rel, SaleReturn rel]
#   VoucherQuery.sum(VoucherQuery.headers, :amount)  # every voucher
#   VoucherQuery.lines('Purchase').first.joins(:product)
module VoucherQuery
  HEADER_MODELS = %w[Purchase PurchaseReturn Sale SaleReturn].freeze

  # Lines pdf_details reads on each split copy during a ledger PDF export.
  LEGACY_COPY_INCLUDES = {
    'Purchase' => { purchase_items: %i[product item] },
    'PurchaseReturn' => { purchase_return_items: %i[product item] },
    'Sale' => { sale_items: %i[product item] },
    'SaleReturn' => { sale_return_items: %i[product item] }
  }.freeze

  TYPES = {
    'Purchase' => 'Purchase', 'InWard' => 'Purchase',
    'PurchaseReturn' => 'PurchaseReturn', 'InwardReturn' => 'PurchaseReturn',
    'Sale' => 'Sale', 'OutWard' => 'Sale', 'ReSaleDeal' => 'Sale', 'NewSaleDeal' => 'Sale',
    'SaleReturn' => 'SaleReturn', 'OutWardReturn' => 'SaleReturn'
  }.freeze

  # purchase_sale_details.transaction_type's integers, for params and saved
  # filters that still carry them.
  LEGACY_TYPE_NAMES = %w[Purchase Sale SaleReturn PurchaseReturn InWard OutWard
                         InwardReturn OutWardReturn ReSaleDeal NewSaleDeal].freeze

  PURCHASE_KINDS = %w[Purchase PurchaseReturn InWard InwardReturn].freeze
  SALE_KINDS     = %w[Sale SaleReturn OutWard OutWardReturn ReSaleDeal NewSaleDeal].freeze

  module_function

  # 'Sale', :Sale, 1 or '1' => 'Sale'; nil for anything else.
  def type_name(value)
    name = value.to_s
    name = LEGACY_TYPE_NAMES[name.to_i] if name.match?(/\A\d+\z/)
    TYPES.key?(name) ? name : nil
  end

  # The model a legacy type's vouchers live in.
  def model_for(type)
    name = type_name(type) or raise ArgumentError, "unknown voucher type #{type.inspect}"
    TYPES.fetch(name).constantize
  end

  def line_model_for(type)
    "#{model_for(type).name}Item".constantize
  end

  # The vouchers of the given legacy types, as one relation per table they
  # live in; every voucher when no type is given.
  def headers(*types)
    relations(types.flatten) { |model| model }
  end

  # The lines of vouchers of the given legacy types, one relation per table.
  def lines(*types)
    relations(types.flatten) { |model| "#{model.name}Item".constantize }
  end

  # The split voucher VoucherSplit::Backfill copied the legacy voucher
  # `legacy_id` (a purchase_sale_details id) into, nil when there is none.
  def copy_of(legacy_id)
    return if legacy_id.blank?

    HEADER_MODELS.each do |name|
      model = name.constantize
      next unless model.connection.schema_cache.columns_hash(model.table_name).key?('legacy_psd_id')

      copy = model.find_by(legacy_psd_id: legacy_id)
      return copy if copy
    end
    nil
  end

  # Fills +into+ (legacy_psd_id => voucher or nil) with at most four queries per
  # header table, instead of up to four per id (#copy_of in a loop).
  def preload_legacy_copies(legacy_ids, into:)
    legacy_ids = Array(legacy_ids).map(&:presence).compact.uniq
    return into if legacy_ids.empty?

    remaining = legacy_ids.reject { |id| into.key?(id) }
    HEADER_MODELS.each do |name|
      break if remaining.empty?

      model = name.constantize
      next unless model.connection.schema_cache.columns_hash(model.table_name).key?('legacy_psd_id')

      scope = model.where(legacy_psd_id: remaining)
      includes = LEGACY_COPY_INCLUDES[name]
      scope = scope.includes(includes) if includes
      scope.find_each { |copy| into[copy.legacy_psd_id] = copy }
      remaining = remaining.reject { |id| into.key?(id) }
    end
    remaining.each { |id| into[id] = nil }
    into
  end

  def sum(relations, column)
    relations.sum { |rel| rel.sum(column).to_f }
  end

  def count(relations)
    relations.sum(&:count)
  end

  # Grouped sums of several relations, merged into one hash.
  def group_sum(relations, group, column)
    relations.each_with_object({}) do |rel, acc|
      rel.group(group).sum(column).each { |key, value| acc[key] = acc.fetch(key, 0) + value.to_f }
    end
  end

  def relations(types)
    names = types.map { |t| type_name(t) || raise(ArgumentError, "unknown voucher type #{t.inspect}") }
    by_model = (names.presence || TYPES.keys).group_by { |name| TYPES.fetch(name) }
    HEADER_MODELS.filter_map do |model_name|
      kinds = by_model[model_name] or next
      model = yield(model_name.constantize)
      types.empty? ? model.all : model.where(kind: kinds)
    end
  end
  private_class_method :relations
end
