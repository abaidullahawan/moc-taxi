class ProductStock < ApplicationRecord
  acts_as_paranoid

  belongs_to :product
  # The Stock Logs rows this row caused (see the stock logging below).
  has_many :stock_logs, class_name: 'ProductStockLog', as: :source

  has_paper_trail ignore: [:updated_at]

  # Stock Logs (ProductStockLog). A Stock Detail row's stock is a figure of its
  # own — nothing here moves the product's stock — but it is still stock of that
  # product, so each change is logged against the product, with this row as
  # the cause ("Stock detail #12") and the row's figures as before/after. The
  # product is on the log row itself, so the history keeps it even once this
  # row is deleted for good.
  #
  # Archiving a row takes its stock out of every total (the dashboards and
  # summaries read live rows only) and restoring puts it back, so both are
  # logged. really_destroy! stamps deleted_at before it runs the destroy
  # callbacks, so whether the row still counted is read ahead of that: deleting
  # one already archived is not a second change.
  after_create :log_stock_added
  after_update :log_stock_edit, if: -> { saved_change_to_stock? || saved_change_to_product_id? }
  before_real_destroy :remember_stock_for_real_destroy
  before_destroy :remember_stock_for_destroy
  after_destroy :log_stock_removed, unless: :stock_already_removed?
  # paranoia runs the restore callbacks even for a row it left deleted.
  after_restore :log_stock_added, unless: :paranoia_destroyed?

  # A stock row has no name of its own — it is identified by its product. This
  # is what the CRM index's filter reads for its option labels, and it matches
  # the `product_title` Ransack key the Product column sorts on, so the label
  # and the sort agree.
  #
  # allow_nil: belongs_to :product is validated, but a row whose product was
  # deleted still loads, and the filter must list it rather than raise.
  delegate :title, to: :product, prefix: true, allow_nil: true

  private

  def log_stock_added
    log_stock(product_id, 0, stock)
  end

  def log_stock_removed
    log_stock(product_id, stock, 0)
  end

  # A row moved to another product leaves the old one and joins the new one.
  def log_stock_edit
    before, after = saved_change_to_stock || [stock, stock]
    unless saved_change_to_product_id?
      return log_stock(product_id, before, after, note: stock_log_in_out_note)
    end

    from_id, to_id = saved_change_to_product_id
    log_stock(from_id, before, 0, note: "Moved to #{stock_log_product_name(to_id)}")
    log_stock(to_id, 0, after,
              note: ["Moved from #{stock_log_product_name(from_id)}", stock_log_in_out_note].compact.join(' · '))
  end

  def log_stock(product_id, before, after, note: nil)
    product = Product.with_deleted.find_by(id: product_id) if product_id
    return unless product

    ProductStockLog.record!(product, before: before, after: after, note: note, source: self)
  end

  def stock_log_product_name(id)
    Product.with_deleted.find_by(id: id)&.title.presence || "product ##{id}"
  end

  # The row's In / Out figures, when the edit moved them too (a blank saved as
  # 0 is not a move).
  def stock_log_in_out_note
    { 'In' => saved_change_to_in_stock, 'Out' => saved_change_to_out_stock }
      .compact.reject { |_, (from, to)| from.to_f == to.to_f }
      .map { |label, (from, to)| "#{label} #{stock_log_figure(from)} → #{stock_log_figure(to)}" }
      .join(' · ').presence
  end

  def stock_log_figure(value)
    ActiveSupport::NumberHelper.number_to_rounded(value.to_f, precision: 2, strip_insignificant_zeros: true)
  end

  def remember_stock_for_real_destroy
    @real_destroy = true
    @stock_already_removed = paranoia_destroyed?
  end

  def remember_stock_for_destroy
    @stock_already_removed = paranoia_destroyed? unless @real_destroy
  end

  def stock_already_removed?
    @stock_already_removed
  end
end
