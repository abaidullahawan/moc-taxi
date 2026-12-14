# frozen_string_literal: true

# Stock moved from one branch to another (Branch): products and raw items,
# and for a product tracked by serial the serials that go with it. The
# company's stock does not change; each line's quantity leaves the From
# branch and reaches the To branch (BranchStock.move!), logged in each.
#
# Stock moves when the transfer is booked and goes back when it is archived:
#   #save_and_book!       a new transfer
#   #update_and_rebook!   an edit: what was booked goes back, then the edit is
#                         booked (checked against the stock with its own back)
#   #archive!             gives the stock back
#   #restore_and_book!    moves it again, if the From branch still has it
#
# The serials sit on the lines (stock_transfer_items.serial), not in
# product_warranties, so a transfer is no purchase or sale on the warranty
# pages; SerialStock reads them for the branch counts.
class StockTransfer < ApplicationRecord
  acts_as_paranoid
  include VoucherCode
  has_paper_trail ignore: [:updated_at]

  belongs_to :from_branch, -> { with_deleted }, class_name: 'Branch', optional: true
  belongs_to :to_branch, -> { with_deleted }, class_name: 'Branch', optional: true
  # Users are in the main database (User.establish_connection): preloaded, never
  # joined, so it is kept out of the list's search (ransackable_associations).
  belongs_to :created_by, class_name: 'User', optional: true
  has_many :stock_transfer_items, -> { order(:id) }, dependent: :destroy, inverse_of: :stock_transfer
  # A new line with nothing picked is skipped; a saved one is always updated.
  accepts_nested_attributes_for :stock_transfer_items, allow_destroy: true,
                                                       reject_if: lambda { |a|
                                                         a['id'].blank? && a['product_id'].blank? && a['item_id'].blank?
                                                       }

  validates :from_branch_id, :to_branch_id, presence: true
  validate :branches_differ
  validate :branches_allowed
  validate :lines_present
  validate :each_product_on_one_line
  validate :enough_stock
  validate :serials_given
  # A phone moved by its IMEI 2, serial or EID moves as its IMEI 1
  # (Imei.resolve_text), so the serial stock follows the unit.
  before_validation do
    lines.each do |line|
      next if line.product_id.blank? || line.serial.blank?

      text, = Imei.resolve_text(line.serial, line.product_id)
      line.serial = text unless text == line.serial
    end
  end

  scope :in_branches, lambda { |ids|
    next all if ids.nil? || BranchStock.all_branches?(ids)

    values = Branch.column_values(ids)
    where(from_branch_id: values).or(where(to_branch_id: values))
  }

  # ---- The list's filters (/stock_transfers, q[...] and d[...]) -------------
  #
  # q[from_branch_key_eq] / q[to_branch_key_eq]: a branch_id column holds NULL
  # for the main branch (Branch.column_values), read here as its id, as
  # VoucherBranch's branch_key does.
  ransacker :from_branch_key, type: :integer do |parent|
    Arel.sql("COALESCE(#{parent.table.name}.from_branch_id, #{Branch.main_id.to_i})")
  end
  ransacker :to_branch_key, type: :integer do |parent|
    Arel.sql("COALESCE(#{parent.table.name}.to_branch_id, #{Branch.main_id.to_i})")
  end

  # A line as the transfer stands: a live transfer's live lines; an archived
  # one's are archived with it (archive! destroys them in the same moment), so
  # those deleted within paranoia's recovery window of it, as
  # restore_and_book! brings back. Lines an earlier edit removed stay out.
  LINE_AS_STANDS_SQL = 'stock_transfer_items.deleted_at IS NULL OR ' \
                       '(stock_transfers.deleted_at IS NOT NULL AND ' \
                       'stock_transfer_items.deleted_at >= stock_transfers.deleted_at - INTERVAL 1 MINUTE)'

  # Transfers with a line that +matching+ (a StockTransferItem relation's
  # conditions) finds, archived ones by the lines archived with them. An
  # EXISTS, so no join repeats a transfer.
  def self.line_exists(matching)
    StockTransferItem.unscoped
                     .where('stock_transfer_items.stock_transfer_id = stock_transfers.id')
                     .where(LINE_AS_STANDS_SQL)
                     .merge(matching)
                     .arel.exists
  end

  # q[touches_branch]: from or to the branch.
  scope :touches_branch, ->(id) { in_branches([id.to_i]) }
  scope :with_product, ->(id) { where(line_exists(StockTransferItem.unscoped.where(product_id: id.to_i))) }
  scope :with_item, ->(id) { where(line_exists(StockTransferItem.unscoped.where(item_id: id.to_i))) }
  scope :with_serial, lambda { |text|
    where(line_exists(StockTransferItem.unscoped.where('stock_transfer_items.serial LIKE ?',
                                                       "%#{sanitize_sql_like(text.to_s.strip)}%")))
  }
  # The free-text search: number, code, comment, either branch, or a line's
  # product, raw item or serial. Named *_or_*_cont so the toolbar's box drives
  # it (crm_scaffold.js findServerSearchField) and Enter searches every record.
  scope :code_or_comment_or_lines_cont, lambda { |text|
    text = text.to_s.strip
    term = "%#{sanitize_sql_like(text)}%"
    branch_ids = Branch.with_deleted.where('title LIKE ?', term).pluck(:id)
    branch_ids += [nil] if Branch.main_id && branch_ids.include?(Branch.main_id)
    product_ids = Product.unscoped.where('title LIKE ?', term).select(:id)
    item_ids = Item.unscoped.where('title LIKE ?', term).select(:id)
    lines = StockTransferItem.unscoped.where('stock_transfer_items.serial LIKE ?', term)
                             .or(StockTransferItem.unscoped.where(product_id: product_ids))
                             .or(StockTransferItem.unscoped.where(item_id: item_ids))
    matches = where('stock_transfers.code LIKE :t OR stock_transfers.comment LIKE :t', t: term)
              .or(where(from_branch_id: branch_ids))
              .or(where(to_branch_id: branch_ids))
              .or(where(line_exists(lines)))
    matches = matches.or(where(id: text.to_i)) if text.match?(/\A\d+\z/)
    matches
  }

  def self.ransackable_scopes(_auth_object = nil)
    %i[touches_branch with_product with_item with_serial code_or_comment_or_lines_cont]
  end

  # Ransack turns a scope's "1" into true and "0" into false; these take ids
  # and text, and id 1 is usually the main branch.
  def self.ransackable_scopes_skip_sanitize_args
    ransackable_scopes
  end

  def self.ransackable_associations(auth_object = nil)
    super - %w[created_by]
  end

  # The lines of +transfers+ (a relation, live or archived) as each stands.
  def self.lines_as_they_stand(transfers)
    StockTransferItem.with_deleted
                     .joins('INNER JOIN stock_transfers ON stock_transfers.id = stock_transfer_items.stock_transfer_id')
                     .where(stock_transfer_id: transfers.unscope(:order, :select).select(:id))
                     .where(LINE_AS_STANDS_SQL)
  end

  class Refused < StandardError; end

  def self.next_voucher_id
    where(created_at: Time.current.all_day).count + 1
  end

  def lines
    stock_transfer_items.reject(&:marked_for_destruction?)
  end

  def save_and_book!
    transaction do
      self.voucher_id ||= self.class.next_voucher_id
      save!
      book_stock!
    end
  end

  # The edit's attributes, with what was booked given back first so the
  # stock check sees it.
  def update_and_rebook!(attributes)
    transaction do
      release_stock!
      assign_attributes(attributes)
      save!
      reload
      book_stock!
    end
  end

  def archive!
    transaction do
      release_stock!
      destroy!
    end
  end

  def restore_and_book!
    transaction do
      restore!(recursive: true, recovery_window: 1.minute)
      reload
      raise Refused, errors.full_messages.to_sentence unless valid?

      book_stock!
    end
  end

  # Whether the user of this request may see it: one of its branches is theirs.
  def in_allowed_branch?
    allowed = Current.allowed_branch_ids
    allowed.nil? || allowed.any? { |id| Branch.same?(id, from_branch_id) || Branch.same?(id, to_branch_id) }
  end

  def quantity_total
    lines.sum { |line| line.quantity.to_f }
  end

  # ---- The list's columns and exports (Download report, Export CSV) --------

  def from_title
    from_branch&.title.presence || Branch.title_for(from_branch_id)
  end

  def to_title
    to_branch&.title.presence || Branch.title_for(to_branch_id)
  end

  def route_title
    "#{from_title} → #{to_title}"
  end

  def list_date
    created_at&.in_time_zone&.strftime('%d-%m-%Y %I:%M %p')
  end

  def list_products
    lines.filter_map { |line| line.stockable&.title }.join(', ')
  end

  def list_line_count
    lines.size
  end

  # 8 rather than 8.0; 2.5 stays 2.5.
  def list_quantity
    format_qty(quantity_total)
  end

  def created_by_name
    created_by&.name
  end

  private

  def book_stock!
    stock_transfer_items.reload.each do |line|
      BranchStock.move!(line.stockable, from_branch_id, to_branch_id, line.quantity, source: self) if line.stockable
    end
  end

  # What the saved transfer moved, moved back: its saved branches and lines.
  def release_stock!
    saved = self.class.unscoped.find(id)
    StockTransferItem.where(stock_transfer_id: id).each do |line|
      next unless line.stockable

      BranchStock.move!(line.stockable, saved.to_branch_id, saved.from_branch_id, line.quantity, source: self)
    end
  end

  def branches_differ
    return unless from_branch_id.present? && Branch.same?(from_branch_id, to_branch_id)

    errors.add(:to_branch_id, 'must be another branch than From')
  end

  # From one of the user's branches, to any open branch.
  def branches_allowed
    if (allowed = Current.allowed_branch_ids) && from_branch_id.present? &&
       allowed.none? { |id| Branch.same?(id, from_branch_id) }
      errors.add(:from_branch_id, 'is not one of your branches')
    end
    return unless new_record? || will_save_change_to_to_branch_id? || will_save_change_to_from_branch_id?

    [[:from_branch_id, from_branch_id], [:to_branch_id, to_branch_id]].each do |field, id|
      errors.add(field, 'is closed') if id.present? && !Branch.active.exists?(id)
    end
  end

  def lines_present
    errors.add(:base, 'Add at least one product or item to move.') if lines.empty?
    return unless lines.any? { |line| line.quantity.to_f <= 0 }

    errors.add(:base, 'Every line needs a quantity above 0.')
  end

  # A product, or a raw item, goes on one line, as on a sale
  # (VoucherSingleLinePerProduct): more of it is that line's quantity. Only
  # when a line brings the repeat in, so a transfer saved with one before this
  # rule still edits and restores. The form refuses the pick itself
  # (stock_transfer_form.js lineAlreadyHas).
  def each_product_on_one_line
    %i[product_id item_id].each do |key|
      lines.select { |line| line[key].present? }.group_by { |line| line[key] }.each_value do |same|
        next if same.size < 2
        next unless same.any? { |line| line.new_record? || line.will_save_change_to_attribute?(key) }

        title = (key == :product_id ? same.first.product&.title : same.first.item&.title).presence || 'A product'
        errors.add(:base, "#{title} is on #{same.size} lines — keep one line and change its quantity.")
      end
    end
  end

  # No line takes more than the From branch holds (lines of one product
  # counted together).
  def enough_stock
    return if from_branch_id.blank?

    wanted = Hash.new(0.0)
    lines.each { |line| wanted[[line.stockable_class, line.stockable_id]] += line.quantity.to_f if line.stockable_id }
    wanted.group_by { |(klass, _), _| klass }.each do |klass, pairs|
      held = BranchStock.quantities(klass, pairs.map { |(_, id), _| id }, [from_branch_id])
      titles = klass.unscoped.where(id: held.keys).pluck(:id, :title).to_h
      pairs.each do |(_, id), qty|
        in_branch = held.fetch(id, 0.0)
        next if qty <= in_branch + BranchStock::EPSILON

        errors.add(:base, "#{titles[id]}: only #{format_qty(in_branch)} in #{Branch.title_for(from_branch_id)}, " \
                          "#{format_qty(qty)} to move.")
        # Also under each of its lines' quantity.
        lines.select { |line| line.stockable_class == klass && line.stockable_id == id }
             .each { |line| line.errors.add(:quantity, "Only #{format_qty(in_branch)} in #{Branch.title_for(from_branch_id)}.") }
      end
    end
  end

  # A product tracked by serial moves with one serial per unit, each in stock
  # in the From branch (SerialStock, side stock_transfer).
  def serials_given
    seen = []
    lines.each do |line|
      next unless line.product&.with_serial

      serials = WarrantySerials.serial_lines(line.serial)
      if serials.size != line.quantity.to_f
        serial_error(line, "#{serials.size} #{'serial'.pluralize(serials.size)} for " \
                           "#{format_qty(line.quantity)} #{'unit'.pluralize(line.quantity.to_f)} — one per unit.")
      end
      twice = serials.map(&:upcase) & seen
      serial_error(line, "Entered twice on this transfer: #{twice.join(', ')}") if twice.any?
      seen.concat(serials.map(&:upcase))
      next if serials.empty? || from_branch_id.blank?

      SerialStock.refusals(serials, side: 'stock_transfer', refused: "Not in stock in #{Branch.title_for(from_branch_id)}",
                                    product_id: line.product_id, voucher_type: 'StockTransfer', voucher_id: id,
                                    branch_id: Branch.public_id(from_branch_id))
                 .each { |message| serial_error(line, message) }
    end
  end

  # In the flash with the product's name, and under the line's Serials box.
  # (Added after the lines' own validation, which would otherwise clear it.)
  def serial_error(line, message)
    errors.add(:base, "#{line.product.title}: #{message}")
    line.errors.add(:serial, message)
  end

  def format_qty(value)
    value = value.to_f
    (value % 1).zero? ? value.to_i.to_s : value.round(2).to_s
  end
end
