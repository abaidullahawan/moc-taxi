function serail_number_purchase_validation(e,value){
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
      url: '/mobileshop/products/purchase_serial_numbers',
      type: 'GET',
      data: { product_id: product_id, serial_numbers: e.currentTarget.value, number_of_serials: number_of_serials, purchase_sale_detail_id: target.dataset.psdId },
      dataType: 'script',
      success: function (result) {
        var currentTarget = target;
        result = JSON.parse(result)
        currentTarget.value = result.unmatched.replace(/\\n/g, '\n')
        $(currentTarget.parentElement.parentElement).find('.product_value_recieved').text(result.number_of_unmatched)
        if (result.matched){
          alert("These Serial Numbers are Already in Database: "+result.matched_data);
        }
     },
     error: function (){
     }
    });
  }
}

function serail_number_sale_validation(e,value){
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
      url: '/mobileshop/products/sale_serial_numbers',
      type: 'GET',
      data: { product_id: product_id, serial_numbers: e.currentTarget.value, number_of_serials: number_of_serials, purchase_sale_detail_id: target.dataset.psdId },
      dataType: 'script',
      success: function (result) {
        var currentTarget = target;
        result = JSON.parse(result)
        currentTarget.value = result.available.replace(/\\n/g, '\n')
        $(currentTarget.parentElement.parentElement).find('.product_value_recieved').text(result.number_of_available)
        if (result.sold_alert && result.not_available_alert){
          alert("These Serial Numbers are Already Sold: "+result.already_sold+" And These are not in Database: "+result.not_available);
        }
        else if(result.sold_alert){
          alert("These Serial Numbers are Already Sold: "+result.already_sold);
        }
        else if(result.not_available_alert){
          alert("These Serial Numbers are not in Database: "+result.not_available);
        }
     },
     error: function (){
     }
    });
  }
}
