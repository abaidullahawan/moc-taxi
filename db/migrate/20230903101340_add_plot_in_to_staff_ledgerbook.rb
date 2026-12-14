class AddPlotInToStaffLedgerbook < ActiveRecord::Migration[6.1]
  def change
    if PosSetting.last&.sys_type=="HousingScheme"
      SalaryDetail.all.each do |salary|
        salary.update(product_id:salary&.purchase_sale_detail&.purchase_sale_items&.first&.product_id)
        comment = ""
        if salary&.purchase_sale_detail&.purchase_sale_items_names_and_quantity!=0 && salary&.purchase_sale_detail&.purchase_sale_items_names_and_quantity!=[] && salary&.purchase_sale_detail&.purchase_sale_items_names_and_quantity!=nil
          comment = 'Rebate Unit: '+salary&.purchase_sale_detail&.purchase_sale_items_names_and_quantity&.first&.first.to_s+ ' X ' + salary&.purchase_sale_detail&.purchase_sale_items_names_and_quantity&.first[11].to_s + '-M ' + salary&.purchase_sale_detail&.purchase_sale_items_names_and_quantity&.first[12].to_s+'-sqr' if salary.comment == "Carriage" 
          comment = 'Own/Resale Unit: '+salary&.purchase_sale_detail&.purchase_sale_items_names_and_quantity&.first&.first.to_s+ ' X ' + salary&.purchase_sale_detail&.purchase_sale_items_names_and_quantity&.first[11].to_s + '-M ' + salary&.purchase_sale_detail&.purchase_sale_items_names_and_quantity&.first[12].to_s+'-sqr' if salary.comment == "Loading"
        end
        salary.staff_ledger_book.update(comment: comment) if comment.present?      
      end
    end
  end
end
