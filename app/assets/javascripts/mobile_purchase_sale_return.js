function set_sale_return(value,id){
  sale_number = $('#purchase_sale_detail_reference_no').val();
  t_type = $('#purchase_sale_detail_transaction_type').val();
  $.ajax({
     type: "GET",// GET in place of POST
     contentType: "application/json; charset=utf-8",
     url: "/products/get_product_data",
     data : {product_id: value, sale_id: sale_number,transaction_type:"sale_return"},
     dataType: "json",
     success: function (result) {
      $("#purchase_sale_detail_purchase_sale_items_attributes_"+id.split("purchase_sale_detail_purchase_sale_items_attributes_")[1].split("_product_id")[0]+"_sale_price").val(result.sale);
      $("#purchase_sale_detail_purchase_sale_items_attributes_"+id.split("purchase_sale_detail_purchase_sale_items_attributes_")[1].split("_product_id")[0]+"_sale_price").attr('min',result.cost);
      $("#purchase_sale_detail_purchase_sale_items_attributes_"+id.split("purchase_sale_detail_purchase_sale_items_attributes_")[1].split("_product_id")[0]+"_sale_price").parent().parent().children('input').val(result.sale);
      $("#purchase_sale_detail_purchase_sale_items_attributes_"+id.split("purchase_sale_detail_purchase_sale_items_attributes_")[1].split("_product_id")[0]+"_quantity").val(1);
      $("#purchase_sale_detail_purchase_sale_items_attributes_"+id.split("purchase_sale_detail_purchase_sale_items_attributes_")[1].split("_product_id")[0]+"_comment").val(result.stock);
      $("#purchase_sale_detail_purchase_sale_items_attributes_"+id.split("purchase_sale_detail_purchase_sale_items_attributes_")[1].split("_product_id")[0]+"_comment").parent().parent().nextAll('span:first').text(result.stock);
      $("#purchase_sale_detail_purchase_sale_items_attributes_"+id.split("purchase_sale_detail_purchase_sale_items_attributes_")[1].split("_product_id")[0]+"_comment").parent().parent().nextAll('span:last.span-cost-price').text(result.cost);
      $("#purchase_sale_detail_purchase_sale_items_attributes_"+id.split("purchase_sale_detail_purchase_sale_items_attributes_")[1].split("_product_id")[0]+"_gst").val(result.gst);
      $("#purchase_sale_detail_purchase_sale_items_attributes_"+id.split("purchase_sale_detail_purchase_sale_items_attributes_")[1].split("_product_id")[0]+"_gst_amount").val((result.sale/100)*result.gst);
      costUpdateReturn();
      $("a.add_fields.new_product").trigger("click");
      if (result.serial)
      {
        $("a.add_fields.new_warranty").trigger("click");
      }
    },
     error: function (){
        window.alert("something wrong!");
     }
  });
}

function serail_number_sale_return_validation(e,value){
  product_id = $("#purchase_sale_detail_product_warranties_attributes_"+value.id.split("purchase_sale_detail_product_warranties_attributes_")[1].split("_serial")[0]+"_product_id").val();
  $(".product").each(function( index ) {
    if($(".product")[index].value==product_id)
    {
      $("#"+value.id).parent().nextAll('span:last').text($(".quantity-price")[index].value)
    }
  });
  var code = (e.keyCode ? e.keyCode : e.which);
  var target = e.currentTarget
  var number_of_serials = $(e.currentTarget.parentElement.parentElement).find('.product_value').text()
  if(code==13)
  {
    $.ajax({
      url: '/mobileshop/products/sale_return_serial_numbers',
      type: 'GET',
      data: { product_id: product_id, serial_numbers: e.currentTarget.value, number_of_serials: number_of_serials, purchase_sale_detail_id: target.dataset.psdId },
      dataType: 'script',
      success: function (result) {
        var currentTarget = target;
        result = JSON.parse(result)
        currentTarget.value = result.available.replace(/\\n/g, '\n')
        $(currentTarget.parentElement.parentElement).find('.product_value_recieved').text(result.number_of_available)
        if(result.not_available_alert){
          alert("These Serial Numbers are not in Database: "+result.not_available);
        }
        else if(result.returned_alert){
          alert("These Serial Numbers are already have been returned: "+result.already_returned);
        }
     },
     error: function (){
     }
    });
  }
}
