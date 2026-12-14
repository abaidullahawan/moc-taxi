# frozen_string_literal: true

# Outwards Helper
module OutwardsHelper

	def sorted_data
        @sorted_data = []
        @pdf_orders.each do |o|
        @sorted_data << {
                            id: o.id,
                            type: o.transaction_type,
                                                    name: o.sys_user&.name,
                                                    status: o.status,
                                                    amount: o.amount,
                                                    items: o.order_items.map { |i|
                                                    { product: i.product&.title,
                                                        marka: i.marka,
                                                        builty_no: i.builty_no,
                                                        vehicle_no: i.vehicle_no,
                                                        challan_no: i.challan_no,
                                                        quantity: i.comment
                                                    }
                                                    }
                        }
        end
        @sorted_data = @sorted_data.sort_by { |ord| ord[:id] }.reverse if (@sorted_data.present? && params[:pdf].eql?("Total Sale PDF A8 Desc"))
    end

    def sorted_show_data
        order_total = @order.order_items&.sum(:quantity)
        @sorted_data = []
          @sorted_data << {
                            id: @order.id,
                            type: @order.transaction_type,
                            total_quantity: order_total,
                            date: @order.created_at&.strftime("%d-%b-%y at %I:%M %p"),
                                                    name: @order.sys_user.name,
                                                    amount: @order.amount,
                                                    items: @order.order_items.map { |i|
                                                    { product: i.product.title,
                                                        marka: i.marka,
                                                        challan_no: i.challan_no,
                                                        quantity: i.comment
                                                    }
                                                    }
                           }
    end

    def sorted_outward_data
        @sorted_data_wise = Hash.new
        @item_wise.each do |item,orders|
            @sorted_data = []
            potato_check = @pdf_orders.first&.purchase_sale_items&.first&.product&.item_type&.title.eql?('Patatos')
            orders.each do |o_i|
            @sorted_data << {
                                id: o_i.id,
                                potato_check: potato_check,
                                type: o_i.transaction_type,
                                name: o_i.sys_user&.name,
                                status: o_i.status,
                                amount: o_i.amount,
                                date: o_i.created_at&.strftime("%d-%b-%y"),
                                items: o_i.purchase_sale_items.map { |c_i|
                                    if c_i.product.item_type.code == item
                                    { product: c_i.product&.title,
                                        marka: c_i.size_13,
                                        builty_no: c_i.size_12,
                                        vehicle_no: c_i.size_11,
                                        challan_no: c_i.size_10,
                                        quantity: c_i.size_9,
                                        room_num: c_i.size_8,
                                        rack_num: c_i.size_7,
                                        in_date: c_i.inward_date&.strftime("%d-%b-%y"),
                                        close_date: c_i.closed_date&.strftime("%d-%b-%y"),
                                        rent_pandri: c_i.rent_pandri,
                                        panelty_pandri: c_i.panelty_pandri,
                                        total_pandri_bill: c_i.total_pandri_bill,
                                        billing_days: c_i.size_5,
                                        total_qty: c_i.size_4,
                                        remain_stock: c_i.size_6
                                    }
                                    end
                                }
                            }
            end
            @sorted_data = @sorted_data.sort_by { |ord| ord[:id] }.reverse if (@sorted_data.present? && params[:pdf].eql?("Total Sale PDF A8 Desc"))
            @sorted_data_wise[item] = @sorted_data
        end
        
    end

    def sorted_outward_show_data
        order_total = @purchase_sale_detail.purchase_sale_items&.pluck('purchase_sale_items.size_9').compact&.map(&:to_f).sum
        bill_total = @purchase_sale_detail.purchase_sale_items&.sum(:total_pandri_bill)
        @sorted_data = []
          @sorted_data << {
                            id: @purchase_sale_detail.id,
                            type: @purchase_sale_detail.transaction_type,
                            amount: @purchase_sale_detail.amount,
                            comment: @purchase_sale_detail.comment,
                            total_quantity: order_total,
                            total_bill: bill_total,
                            labour: @purchase_sale_detail.labour,
                            date: @purchase_sale_detail.created_at&.strftime("%d-%b-%y"),
                                                    name: @purchase_sale_detail.sys_user.name,
                                                    status: @purchase_sale_detail.status,
                                                    amount: @purchase_sale_detail.amount,
                                                    items: @purchase_sale_detail.purchase_sale_items.map { |purchase_sale_item|
                                                    { product: purchase_sale_item.product.title,
                                                        marka: purchase_sale_item.size_13,
                                                        builty_no: purchase_sale_item.size_12,
                                                        vehicle_no: purchase_sale_item.size_11,
                                                        challan_no: purchase_sale_item.size_10,
                                                        quantity: purchase_sale_item.size_9,
                                                        room_num: purchase_sale_item.size_8,
                                                        rack_num: purchase_sale_item.size_7,
                                                        in_date: purchase_sale_item.inward_date&.strftime("%d-%b-%y"),
                                                        close_date: purchase_sale_item.closed_date&.strftime("%d-%b-%y"),
                                                        rent_pandri: purchase_sale_item.rent_pandri,
                                                        panelty_pandri: purchase_sale_item.panelty_pandri,
                                                        total_pandri_bill: purchase_sale_item.total_pandri_bill,
                                                        remain_stock: get_outward_stock_data_for_pdf(@purchase_sale_detail,purchase_sale_item)
                                                    }
                                                    }
                           }
    end

    def get_outward_stock_data_for_pdf(purchase_sale_detail,purchase_sale_item)
        sys_user_id = purchase_sale_detail.sys_user_id
        marka_no = purchase_sale_item.size_13
        challan_no = purchase_sale_item.size_10
        product_id = purchase_sale_item.product_id
    
        out_stock = PurchaseSaleItem.joins(:purchase_sale_detail).where('purchase_sale_details.sys_user_id': sys_user_id, 'purchase_sale_details.transaction_type': "OutWard", 'product_id': product_id, 'size_13': marka_no, 'size_10': challan_no).sum(:size_9)
        in_stock = PurchaseSaleItem.joins(:purchase_sale_detail).where('purchase_sale_details.sys_user_id': sys_user_id, 'purchase_sale_details.transaction_type': "InWard", 'product_id': product_id, 'size_13': marka_no, 'size_10': challan_no).sum(:size_9)
        stock = in_stock.to_f-out_stock.to_f
        return stock
      end
end