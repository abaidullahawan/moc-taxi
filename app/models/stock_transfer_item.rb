# frozen_string_literal: true

# One product (or raw item) on a stock transfer, and for a product tracked by
# serial its serials, one per line. Moves no stock itself: the transfer books
# its lines (StockTransfer).
class StockTransferItem < ApplicationRecord
  acts_as_paranoid

  belongs_to :stock_transfer, inverse_of: :stock_transfer_items
  belongs_to :product, -> { with_deleted }, optional: true
  belongs_to :item, -> { with_deleted }, optional: true

  def stockable
    item_id? ? item : product
  end

  def stockable_class
    item_id? ? Item : Product
  end

  def stockable_id
    item_id? ? item_id : product_id
  end

  def serial_titles
    WarrantySerials.serial_lines(serial)
  end

  # ---- The transfers list's Detailed export: one row per line -------------

  def stockable_title
    stockable&.title
  end

  def stockable_kind
    item_id? ? 'Raw item' : 'Product'
  end

  def serials_text
    serial_titles.join(', ')
  end

  # What the printed transfer calls the serials: IMEI for a phone, as the
  # invoices do (InvoiceReturnsHelper#invoice_serials_label).
  def serials_label
    product&.imei? ? 'IMEI' : 'Serials'
  end

  # 8 rather than 8.0; 2.5 stays 2.5.
  def list_quantity
    value = quantity.to_f
    (value % 1).zero? ? value.to_i.to_s : value.round(2).to_s
  end

  # The transfer's columns, so a line reads on its own (preload
  # stock_transfer: %i[from_branch to_branch]).
  def transfer_number
    stock_transfer_id
  end

  def transfer_code
    stock_transfer&.code
  end

  def transfer_date
    stock_transfer&.list_date
  end

  def transfer_from
    stock_transfer&.from_title
  end

  def transfer_to
    stock_transfer&.to_title
  end
end
