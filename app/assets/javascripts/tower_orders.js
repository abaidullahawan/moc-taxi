
set_sale_order_tower = function(value, id) {
  $.ajax({
    type: 'GET',
    contentType: 'application/json; charset=utf-8',
    url: '/products/get_product_data',
    data: {
      product_id: value
    },
    dataType: 'json',
    success: function(result) {
      $('#order_order_items_attributes_' + id.split('order_order_items_attributes_')[1].split('_product_id')[0] + '_sale_price').val(result.size_3);
      $('#order_order_items_attributes_' + id.split('order_order_items_attributes_')[1].split('_product_id')[0] + '_quantity').val(result.size_1);
      $('#order_order_items_attributes_' + id.split('order_order_items_attributes_')[1].split('_product_id')[0] + '_marla').val(result.marla);
      $('#order_order_items_attributes_' + id.split('order_order_items_attributes_')[1].split('_product_id')[0] + '_square_feet').val(result.square_feet);
      $("#order_order_items_attributes_" + id.split("order_order_items_attributes_")[1].split("_product_id")[0] + "_comment").val(result.stock);
      $("#order_order_items_attributes_" + id.split("order_order_items_attributes_")[1].split("_product_id")[0] + "_comment").parent().parent().nextAll('span:first').text(result.stock);
      $("#order_order_items_attributes_" + id.split("order_order_items_attributes_")[1].split("_product_id")[0] + "_comment").parent().parent().nextAll('span:last.span-cost-price').text(result.cost);
      $('#order_order_items_attributes_' + id.split('order_order_items_attributes_')[1].split('_product_id')[0] + '_gst').val(result.gst);
      $('#order_property_plans_attributes_0_area_in_marla').val(result.size_1*result.sale);
      $('#order_property_plans_attributes_0_price_per_marla').val(result.size_1*result.sale);
      costUpdateReturnOrderTower();
      if (!isNaN($(".stock")[$(".stock").length-1].valueAsNumber))
      $("a.add_fields:not(.follow-ups)").trigger("click");
    },
    error: function() {
      window.alert('something wrong!');
    }
  });
};

set_sale_order_tower_rise = function(value, id) {
  $.ajax({
    type: 'GET',
    contentType: 'application/json; charset=utf-8',
    url: '/tower/products/get_product_data',
    data: {
      product_id: value
    },
    dataType: 'json',
    success: function(result) {
      $('#order_order_items_attributes_' + id.split('order_order_items_attributes_')[1].split('_product_id')[0] + '_sale_price').val(result.size_3);
      $('#order_order_items_attributes_' + id.split('order_order_items_attributes_')[1].split('_product_id')[0] + '_quantity').val(result.size_1);
      $('#order_order_items_attributes_' + id.split('order_order_items_attributes_')[1].split('_product_id')[0] + '_marla').val(result.marla);
      $('#order_order_items_attributes_' + id.split('order_order_items_attributes_')[1].split('_product_id')[0] + '_square_feet').val(result.square_feet);
      $("#order_order_items_attributes_" + id.split("order_order_items_attributes_")[1].split("_product_id")[0] + "_comment").val(result.stock);
      $("#order_order_items_attributes_" + id.split("order_order_items_attributes_")[1].split("_product_id")[0] + "_comment").parent().parent().nextAll('span:first').text(result.stock);
      $("#order_order_items_attributes_" + id.split("order_order_items_attributes_")[1].split("_product_id")[0] + "_comment").parent().parent().nextAll('span:last.span-cost-price').text(result.cost);
      $('#order_order_items_attributes_' + id.split('order_order_items_attributes_')[1].split('_product_id')[0] + '_gst').val(result.gst);
      $('#order_property_plans_attributes_0_area_in_marla').val(result.size_1*result.sale);
      $('#order_property_plans_attributes_0_price_per_marla').val(result.size_1*result.sale);
      $('#order_property_plans_attributes_0_payment_type').val('Installments')
      installment_show_hide('Installments')
      $('#order_property_plans_attributes_0_no_of_installments').val(result.size_4)
      $('#order_property_plans_attributes_0_advance').val(result.size_9)
      $('#order_property_plans_attributes_0_digging').val(result.size_5)
      $('#order_property_plans_attributes_0_installment').val(result.size_2)
      $('#order_property_plans_attributes_0_six_month_installment').val(result.size_7)
      $('#order_property_plans_attributes_0_grey').val(result.size_6)
      $('#order_property_plans_attributes_0_possession').val(result.size_8)
      generateInstallmentPlan()
      costUpdateReturnOrderTower();
      if (!isNaN($(".stock")[$(".stock").length-1].valueAsNumber))
      $("a.add_fields:not(.follow-ups)").trigger("click");
      $('#installments_detailed_list_outer').addClass('hidden')
    },
    error: function() {
      window.alert('something wrong!');
    }
  });
};

costUpdateReturnOrderTower = function() {
  var carriage, cost_price, detail_discount_price, discount_price, i, loading, pack_price, quantity_price, total_bill;
  carriage = $('#order_carriage').val() !== '' ? parseFloat($('#order_carriage').val()) : 0;
  loading = $('#order_loading').val() !== '' ? parseFloat($('#order_loading').val()) : 0;
  $('#order_total_bill').val(Number(carriage + loading).toFixed(2));
  $('.purchase_sale_detail_total_bill').text($('#order_total_bill').val());
  i = void 0;
  i = 0;
  gst_amount = 0;
  gst = 0;
  with_carriage = 0;
  sale_price_entry = 0;
  while (i < $('.cost-price').length) {
    if (!orderLineRemoved($('.quantity-price')[i]) && !isNaN(parseFloat($('.cost-price')[i].value)) && !isNaN(parseFloat($('.quantity-price')[i].value)) && !isNaN(parseFloat($('#order_total_bill').val()))) {
      if($('.marla')[i])
      {
        // marla = $('.marla')[i].value !== '' ? parseFloat($('.marla')[i].value) : 0;
        square_feet = $('.square_feet')[i].value !== '' ? parseFloat($('.square_feet')[i].value) : 0;
        if(square_feet>0)
        {
          area_in_marla = (parseFloat(square_feet));
          cost_price = parseFloat($('.cost-price')[0].value);
          total_price = (cost_price*area_in_marla).toFixed(2);
          $('.quantity-price')[i].value = area_in_marla;
          $('#order_property_plans_attributes_0_area_in_marla').val(area_in_marla);
          $('#order_property_plans_attributes_0_price_per_marla').val(parseFloat($('.cost-price')[0].value));
          $('#order_property_plans_attributes_0_total_price_diabled').val(total_price);
          $('#order_property_plans_attributes_0_total_price').val(total_price)
        }
      }
      pack_price = 1;
      quantity_price = parseFloat($('.quantity-price')[i].value);
      cost_price = parseFloat($('.cost-price')[i].value);
      total_bill = parseFloat($('#order_total_bill').val());
      discount_price = parseFloat($('.discount-price')[i].value);
      if ($(".gst-total")[i]!=undefined)
      {
        gst=parseFloat($(".gst-per")[i].value) || 0;
        $(".gst-total")[i].value=Number((Number(cost_price*(quantity_price*pack_price)).toFixed(2)/100)*gst ).toFixed(2);
        gst_amount=parseFloat($(".gst-total")[i].value);
      }

      // detail_discount_price = parseFloat($('#order_discount_price').val());
      // $('#order_discount_price').val(discount_price + detail_discount_price);
      sale_price_entry += Number(cost_price * quantity_price * pack_price)
      $('#order_total_bill').val(Number(cost_price * quantity_price * pack_price + total_bill + gst_amount).toFixed(2));
      $('.purchase_sale_detail_total_bill').text($('#order_total_bill').val());
      $('.total-cost-price')[i].value = Number(cost_price * quantity_price * pack_price).toFixed(2);
      with_carriage += Number($('.total-cost-price')[i].value*Number($('#order_extra_charges').val()));
      $('#total_price').val(Number(cost_price * quantity_price * pack_price + $('#order_total_bill').val()).toFixed(2));
    }
    i++;
  }

  i = 0;
  while (i < $('.cost-price-return').length) {
    if (!orderLineRemoved($('.quantity-price-return')[i]) && !isNaN(parseFloat($('.cost-price-return')[i].value)) && !isNaN(parseFloat($('.quantity-price-return')[i].value)) && !isNaN(parseFloat($('#order_total_bill').val()))) {
      pack_price = 1;
      quantity_price = parseFloat($('.quantity-price-return')[i].value);
      cost_price = parseFloat($('.cost-price-return')[i].value);
      total_bill = parseFloat($('#order_total_bill').val());
      discount_price = parseFloat($('.discount-price-return')[i].value);
      // detail_discount_price = parseFloat($('#order_discount_price').val());
      // $('#order_discount_price').val(Number(discount_price + detail_discount_price).toFixed(2));
      $('#order_total_bill').val(Number(total_bill - (cost_price * quantity_price * pack_price)).toFixed(2));
      $('.purchase_sale_detail_total_bill').text($('#order_total_bill').val());
      $('.total-cost-price-return')[i].value = Number(cost_price * quantity_price * pack_price).toFixed(2);
      $('#total_price').val(Number(cost_price * quantity_price * pack_price + $('#order_total_bill').val()).toFixed(2));
    }
    i++;
  }
  $('#order_carriage').val(with_carriage);
  $('#order_total_bill').val(Number(with_carriage + sale_price_entry).toFixed(2));
  $('.purchase_sale_detail_total_bill').text($('#order_total_bill').val());
  remaingUpdateAmountOrder();
};
