// Place all the behaviors and hooks related to the matching controller here.
// All this logic will automatically be available in application.js.
// You can use CoffeeScript in this file: http://coffeescript.org/

marlaSqftCalculation = function() {
    var marla = $('.marla').val();
    var squareFeet = $('.square_feet').val();
    var total_count = parseFloat(marla)+(parseFloat(squareFeet)/225);
    $('.quantity-price').val(total_count.toFixed(5))
    saleCostUpdateReturn()
};

marlaSqftCalculationTower = function() {
    var marla = $('.marla').val();
    var squareFeet = $('.square_feet').val();
    var total_count = (parseFloat(squareFeet));
    $('.quantity-price').val(total_count.toFixed(2))
    saleCostUpdateReturnTower()
};



function set_sale_for_mobile(value,id){
    order_number=$('#purchase_sale_detail_order_id').val();
    purchase_number=$('#purchase_sale_detail_id').val();
    sale_number = $('#purchase_sale_detail_reference_no').val();
    t_type = $('#purchase_sale_detail_transaction_type').val();
    $.ajax({
       type: "GET",// GET in place of POST
       contentType: "application/json; charset=utf-8",
       url: "/products/get_product_data",
       data : {product_id: value,order_id: order_number,purchase_id: purchase_number,transaction_type:"sale", sale_id: sale_number, type: t_type},
       dataType: "json",
       success: function (result) {
         $("#purchase_sale_detail_purchase_sale_items_attributes_"+id.split("purchase_sale_detail_purchase_sale_items_attributes_")[1].split("_product_id")[0]+"_sale_price").val(result.sale);
         $("#purchase_sale_detail_purchase_sale_items_attributes_"+id.split("purchase_sale_detail_purchase_sale_items_attributes_")[1].split("_product_id")[0]+"_sale_price").parent().parent().children('input').val(result.sale);
         $("#purchase_sale_detail_purchase_sale_items_attributes_"+id.split("purchase_sale_detail_purchase_sale_items_attributes_")[1].split("_product_id")[0]+"_quantity").val(1);
         $("#purchase_sale_detail_purchase_sale_items_attributes_"+id.split("purchase_sale_detail_purchase_sale_items_attributes_")[1].split("_product_id")[0]+"_comment").val(result.stock);
         $("#purchase_sale_detail_purchase_sale_items_attributes_"+id.split("purchase_sale_detail_purchase_sale_items_attributes_")[1].split("_product_id")[0]+"_comment").parent().parent().nextAll('span:first').text(result.stock);
         $("#purchase_sale_detail_purchase_sale_items_attributes_"+id.split("purchase_sale_detail_purchase_sale_items_attributes_")[1].split("_product_id")[0]+"_comment").parent().parent().nextAll('span:last.span-cost-price').text(result.cost);
         $("#purchase_sale_detail_purchase_sale_items_attributes_"+id.split("purchase_sale_detail_purchase_sale_items_attributes_")[1].split("_product_id")[0]+"_gst").val(result.gst);
         $("#purchase_sale_detail_purchase_sale_items_attributes_"+id.split("purchase_sale_detail_purchase_sale_items_attributes_")[1].split("_product_id")[0]+"_gst_amount").val((result.sale/100)*result.gst);
         if ($("#purchase_sale_detail_purchase_sale_items_attributes_"+id.split("purchase_sale_detail_purchase_sale_items_attributes_")[1].split("_product_id")[0]+"_comment").parent().parent().nextAll('span:first').text()<=0 && (result.sys_type!="batha" && result.sys_type!="FastFood" && result.sys_type!="Factory" && result.sys_type!="SaleMan"))
         {
           alert("Stock less then 0 please Add Stock first");
           $(".return.remove_fields.dynamic:last").click();
           $("a.add_fields.new_product").trigger("click");
         }
         else{
           costUpdateReturn();
           if ((!isNaN($(".stock")[$(".stock").length-1].valueAsNumber)) && $("#purchase_sale_detail_purchase_sale_items_attributes_"+id.split("purchase_sale_detail_purchase_sale_items_attributes_")[1].split("_product_id")[0]+"_purchase_sale_type").val()!="Return_type")
           {
             $("a.add_fields.new_product").trigger("click");
             if (result.serial)
             {
               $("a.add_fields.new_warranty").trigger("click");
               setTimeout(function(){
                 $(".product_serial_no:last").text(result.warranty_list);
               }, 100);
             }
           }
         }
       },
       error: function (){
          window.alert("something wrong!");
       }
    });
  }