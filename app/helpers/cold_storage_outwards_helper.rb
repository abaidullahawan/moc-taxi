module ColdStorageOutwardsHelper
  def get_outward_stock_data_for_pdf
    sys_user_id = @purchase_sale_item.sys_user_id
    marka_no = @purchase_sale_item.size_13
    challan_no = @purchase_sale_item.size_10
    product_id = @purchase_sale_item.product_id

    out_stock = PurchaseSaleItem.joins(:purchase_sale_detail).where('purchase_sale_details.sys_user_id': sys_user_id, 'purchase_sale_details.transaction_type': "OutWard", 'product_id': product_id, 'size_13': marka_no, 'size_10': challan_no).sum(:size_9)
    in_stock = PurchaseSaleItem.joins(:purchase_sale_detail).where('purchase_sale_details.sys_user_id': sys_user_id, 'purchase_sale_details.transaction_type': "InWard", 'product_id': product_id, 'size_13': marka_no, 'size_10': challan_no).sum(:size_9)
    stock = in_stock.to_f-out_stock.to_f

    respond_to do |format|
      format.json { render json: stock }
    end
  end
end
