# frozen_string_literal: true

# GET <returns>/returnable: what each line of a return (or a Damage, on the
# Damage / Settlement pages) being entered may still take back, for the form
# to show and check as it is typed
# (billing_totals.js, refreshReturnLimits). The figures are ReturnLimit's, the
# same the save is checked against (VoucherReturnLimit).
#
#   ?sys_user_id=12&source_id=54397&voucher_id=50&keys[]=product_id:646
#   # => { limits: { "product_id:646" => { returnable: 32.0, basis: "32 sold on sale #54397", held: 0.0, ... } } }
#
# voucher_id: the return being edited, which does not count against itself.
# held: what it holds as saved, which an edit for the same party and invoice
# may keep even past the limit (VoucherReturnLimit).
module ReturnLimitLookup
  extend ActiveSupport::Concern

  def returnable
    klass = @model_name.constantize
    keys = Array(params[:keys]).filter_map { |key| ReturnLimit.parse_key(key) }
    # No party yet still has an answer on a purchase return: its stock.
    return render(json: { limits: {} }) if keys.empty?

    saved = klass.find_by(id: params[:voucher_id]) if params[:voucher_id].present?
    limits = ReturnLimit.new(klass, sys_user_id: params[:sys_user_id], source_id: params[:source_id],
                                    except_id: saved&.id, direction: return_limit_direction,
                                    branch_id: lookup_branch_id).for(keys)
    same = saved && saved.sys_user_id.to_s == params[:sys_user_id].to_s &&
           saved.return_source_id.to_s == params[:source_id].to_s
    held = same ? ReturnLimit.held(saved) : Hash.new(0.0)

    render json: { limits: limits.to_h { |key, limit| [ReturnLimit.key_param(key), limit.as_json.merge(held: held[key])] } }
  end

  # GET <returns>/returnable_serials: the serials of a product this return may
  # take back, for the form's tick list (billing_totals.js, loadSerialChecks).
  #
  #   ?product_id=646&sys_user_id=12&source_id=54397&voucher_id=50
  #   # => { serials: ["ABC1", "ABC2"] }, or { serials: null } on a sale
  #   #    return with no customer yet
  def returnable_serials
    serials = SerialStock.returnable(return_serial_side, params[:product_id],
                                     source_id: params[:source_id], party_id: params[:sys_user_id],
                                     voucher_type: @model_name, voucher_id: params[:voucher_id],
                                     branch_id: (lookup_branch_id if branches_enabled?))
    render json: { serials: serials, numbers: returnable_phone_numbers(serials) }
  end

  private

  # { IMEI1 => { "imei_2" =>, "device_serial" =>, "eid" => } } of the phones
  # listed, blanks left out, so scanning any of a phone's numbers into the
  # return's finder ticks it (billing_totals.js, listedSerials). {} for a
  # product not tracked by IMEI, or a tenant without the columns.
  def returnable_phone_numbers(serials)
    list = Array(serials)
    cols = Imei.columns
    return {} if list.empty? || params[:product_id].blank? || cols.empty?
    return {} unless Product.unscoped.find_by(id: params[:product_id])&.imei?

    SerialNumber.where(product_id: params[:product_id], title: list)
                .order(:voucher_date, :id)
                .pluck(:title, *cols)
                .each_with_object({}) do |(title, *values), out|
                  fields = cols.zip(values).select { |_, v| v.present? }.to_h
                  out[title] = fields if fields.any?
                end
  end

  # The form's branch (?branch_id=), one of the user's; else theirs by default.
  def lookup_branch_id
    id = params[:branch_id].presence&.to_i
    id && allowed_branch_ids.include?(id) ? id : default_branch_id
  end

  # A Damage / Settlement controller names its direction; a return's comes
  # with its class.
  def return_limit_direction
    respond_to?(:settlement_direction, true) ? settlement_direction : nil
  end

  # The side SerialStock checks this voucher's serials on: sale_return,
  # purchase_return, sale_settlement or purchase_settlement.
  def return_serial_side
    return_limit_direction ? "#{return_limit_direction}_settlement" : @model_name.underscore
  end

  # For a return made from +source+ (new?return_id=): { key => quantity } still
  # to return of what it carried -- on a purchase return no more than is in
  # stock -- which its lines then draw from in order.
  def returnable_left(source)
    keys = source.line_items.filter_map { |line| ReturnLimit.key_of(line) }
    ReturnLimit.new(@model_name.constantize, sys_user_id: source.sys_user_id, source_id: source.id,
                                             direction: return_limit_direction,
                                             branch_id: (Branch.public_id(source.branch_id) if source.has_attribute?(:branch_id)))
               .for(keys).transform_values(&:returnable)
  end

  # The quantity a copied +line+ opens with: its own, or what is left of it if
  # less; nil when nothing is. An invoice's own return line (an exchange) is
  # back already.
  def returnable_quantity(left, line)
    return if line.purchase_sale_type.to_s == 'Return_type'

    key = ReturnLimit.key_of(line)
    return line.quantity unless key && left.key?(key)

    quantity = [line.quantity.to_f, left[key]].min
    left[key] -= quantity
    quantity if quantity > ReturnLimit::EPSILON
  end

  # For a return made from +source+: { product_id => [serials] } it may still
  # take back of the serials +source+ carried (SerialStock.returnable): a
  # purchase return leaves out those sold since, a sale return those back.
  def returnable_serials_of(source)
    side = return_serial_side
    source.product_warranties.map(&:product_id).compact.uniq.to_h do |product_id|
      [product_id, SerialStock.returnable(side, product_id, source_id: source.id)]
    end
  end

  # { product_id => units } a copied line of a product tracked by serial
  # number may open with: one per serial left, shared by its lines in order.
  def serial_units_left(serials)
    tracked = Product.where(id: serials.keys, with_serial: true).pluck(:id)
    serials.slice(*tracked).transform_values(&:size)
  end

  # +quantity+ no more than the serials left for the line's product, drawn
  # from +units+; nil when none are.
  def serial_capped_quantity(quantity, line, units)
    left = units[line.product_id]
    return quantity unless left

    quantity = [quantity.to_f, left].min
    units[line.product_id] -= quantity
    quantity if quantity.positive?
  end

  # One warranty row per returned product with serials left, nothing ticked:
  # the form lists them (loadSerialChecks) and the user ticks, finds or scans
  # the ones coming back, the line's quantity following the ticks. They used
  # to open all ticked, so a partial return meant unticking the rest.
  def build_returnable_serials(serials)
    returned = @model_object.send(line_items_assoc).map(&:product_id)
    serials.each do |product_id, list|
      next unless returned.include?(product_id) && list.present?

      @model_object.product_warranties.build(product_id: product_id)
    end
  end

  # The one serial a return from +source+ opens on (new?return_id=&serial=,
  # "Create return of this serial" on the warranty pages), as [product_id,
  # serial] when +source+ can still take it back: the return then carries only
  # that product's line, one unit, with the serial ticked. A serial gone since
  # (back already, or bought and sold on) opens the whole return, saying so.
  def single_return_serial(source, serials)
    wanted = params[:serial].to_s.strip
    return if wanted.blank?

    serials.each do |product_id, list|
      found = Array(list).find { |serial| serial.to_s.casecmp?(wanted) }
      return [product_id, found] if found
    end
    gone = source.is_a?(Purchase) ? 'returned or sold' : 'returned'
    flash.now[:alert] = "Serial #{wanted} has been #{gone} already; this is what is left of " \
                        "#{source.class.name.downcase} #{source.code_or_number} to return."
    nil
  end

  # The warranty rows a return from an invoice opens with: the one serial it
  # was opened for (single_return_serial), ticked, or every product's list with
  # nothing ticked.
  def build_return_serials(serials, single)
    return build_returnable_serials(serials) unless single && @model_object.send(line_items_assoc).any?

    @model_object.product_warranties.build(product_id: single.first, serial: single.last)
  end

  # A return (or a Damage) made from an invoice of several lines opens with
  # each line unticked, and the user ticks the ones coming back: the form's
  # "Return" tick on each line (billing_totals.js, "Lines picked from the
  # invoice"). A partial return used to mean removing every line that stays.
  # One line, or the one serial the return was opened for, has nothing to
  # pick from.
  def pick_return_lines(single = nil)
    @pick_return_lines = !single && @model_object.send(line_items_assoc).size > 1
  end

  # Everything on +source+ is back -- or, bought units tracked by serial
  # number, sold since: the return opens on one blank line, saying so.
  # A Damage opens on a plain blank line, not a return-type one.
  def nothing_left_to_return(source)
    damage = return_limit_direction.present?
    @model_object.send(line_items_assoc).build(damage ? {} : { purchase_sale_type: 'Return_type' })
    gone = source.is_a?(Purchase) ? 'returned or sold' : 'returned'
    gone += ' or claimed damaged' if damage
    flash.now[:alert] = "Everything on #{source.class.name.downcase} #{source.code_or_number} has been #{gone} already."
  end
end
