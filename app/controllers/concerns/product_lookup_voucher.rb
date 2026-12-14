# frozen_string_literal: true

# get_product_data prices a product from the lines of an invoice: the one being
# edited (its own lines keep their prices) or, for a return, the invoice it is
# raised against. The split forms say which table the id is in (voucher_type);
# without it the lookup's transaction_type decides the side.
module ProductLookupVoucher
  extend ActiveSupport::Concern

  private

  def product_lookup_voucher(id)
    model = VoucherQuery::HEADER_MODELS.include?(params[:voucher_type]) ? params[:voucher_type].constantize : nil
    model ||= params[:transaction_type].to_s.start_with?('purchase') ? Purchase : Sale
    model.find_by(id: id)
  end
end
