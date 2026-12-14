module ProductStocksHelper

  def sorted_data
    @sorted_data = []
    @stocks.each do |s|
      @sorted_data << {
                        id: s.id,
												product: s.product.title,
												in: s.in_stock.to_f.round(2),
												out: s.out_stock.to_f.round(2),
                        stock: s.stock.to_f.round(2),
                        cost: s.cost_price.to_f.round(2),
                        sale: s.sale_price.to_f.round(2),
												time: s.created_at.strftime("%d-%m-%y"),
                       }
    end
  end

  def get_data_for_product_stocks_csv
		temp=[]
		@stocks.each do |s|
      data1 = s.product.title
      data2 = s.in_stock.to_f.round(2)
      data3 = s.out_stock.to_f.round(2)
      data4 = s.stock.to_f.round(2)
      data5 = s.cost_price.to_f.round(2)
      data6 = s.sale_price.to_f.round(2)
      data7 = s.created_at&.strftime('%d-%m-%Y')
      temp.push([data1, data2, data3, data4, data5, data6, data7])
		end

		return temp
	end
end
