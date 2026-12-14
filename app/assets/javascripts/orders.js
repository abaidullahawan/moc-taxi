 // Place all the behaviors and hooks related to the matching controller here.
//  All this logic will automatically be available in application.js.
// You can use CoffeeScript in this file: http://coffeescript.org/
var costUpdateReturnOrder, remaingUpdateAmountOrder, set_sale_order;

function orderLineRemoved(qty) {
  var $row = $(qty).closest('.nested-fields');
  if ($row.length) return $row.css('display') === 'none';
  return $(qty).parent().parent().parent().css('display') === 'none';
}

costUpdateReturnOrder = function() {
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
  gst_entry = 0;

  while (i < $('.cost-price').length) {
    if (!orderLineRemoved($('.quantity-price')[i]) && !isNaN(parseFloat($('.cost-price')[i].value)) && !isNaN(parseFloat($('.quantity-price')[i].value)) && !isNaN(parseFloat($('#order_total_bill').val()))) {
      if($('.marla')[i])
      {
        marla = $('.marla')[i].value !== '' ? parseFloat($('.marla')[i].value) : 0;
        square_feet = $('.square_feet')[i].value !== '' ? parseFloat($('.square_feet')[i].value) : 0;
        if(marla>0 || square_feet>0)
        {
          area_in_marla = (parseFloat(marla)+(parseFloat(square_feet)/Number($("#order_marla_size").val())));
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
      gst_amount = 0;
      if ($(".gst-total")[i]!=undefined)
      {
        // A line saved before purchase order lines carried a GST % has none:
        // NaN here made the running total NaN and dropped every later line.
        gst=parseFloat($(".gst-per")[i].value) || 0;
        $(".gst-total")[i].value=Number((Number(cost_price*(quantity_price*pack_price)).toFixed(2)/100)*gst ).toFixed(2);
        gst_amount=parseFloat($(".gst-total")[i].value);
      }

      // detail_discount_price = parseFloat($('#order_discount_price').val());
      // $('#order_discount_price').val(discount_price + detail_discount_price);
      sale_price_entry += Number(cost_price * quantity_price * pack_price)
      gst_entry += gst_amount;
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
  // A GST order's bill includes its lines' GST, as a GST invoice's does
  // (billing_totals.js); it used to be left out here, so the bill, Remaining
  // and Discount % all ignored the GST the order charges.
  $('#order_total_bill').val(Number(with_carriage + sale_price_entry + gst_entry).toFixed(2));
  $('.purchase_sale_detail_total_bill').text($('#order_total_bill').val());
  remaingUpdateAmountOrder();
};

// Removing a line or a return line re-totals the order. The pages listen on
// #data_list / #return_links / #new_links, but the line rows sit in the line
// items card outside all three, so removing a line on edit left the totals as
// they were. Bound once here; cocoon's event bubbles up from the row's parent.
$(document).on('cocoon:after-remove', function(e, $row) {
  if ($('#order_total_bill').length && $row && $row.find('.quantity-price, .quantity-price-return').length) {
    costUpdateReturnOrder();
  }
});

remaingUpdateAmountOrder = function() {
  var discount_amount, discount_price, final_discount_amount, total_amount, total_bill;
  total_bill = $('#order_total_bill').val() !== '' ? vaToFloat($('#order_total_bill').val()) : 0;
  discount_price = $('#order_discount_price').val() !== '' ? vaToFloat($('#order_discount_price').val()) : 0;
  discount_amount = $('.purchase_sale_discount_amount').text() !== '' && $('.purchase_sale_discount_amount').text() !== 'NaN' ? vaToFloat($('.purchase_sale_discount_amount').text()) : 0;
  final_discount_amount = vaToFloat(total_bill - discount_price);
  $('.purchase_sale_discount_amount').text(final_discount_amount);
  total_amount = $('#order_amount').val() !== '' ? vaToFloat($('#order_amount').val()) : 0;
  $('.purchase_sale_detail_amount').text(vaToFloat(final_discount_amount - total_amount));
};

set_sale_order = function(value, id) {
  $.ajax({
    type: 'GET',
    contentType: 'application/json; charset=utf-8',
    url: '/products/get_product_data',
    data: {
      product_id: value
    },
    dataType: 'json',
    success: function(result) {
      $('#order_order_items_attributes_' + id.split('order_order_items_attributes_')[1].split('_product_id')[0] + '_sale_price').val(result.sale);
      $('#order_order_items_attributes_' + id.split('order_order_items_attributes_')[1].split('_product_id')[0] + '_quantity').val(1);
      $("#order_order_items_attributes_" + id.split("order_order_items_attributes_")[1].split("_product_id")[0] + "_comment").val(result.stock);
      $("#order_order_items_attributes_" + id.split("order_order_items_attributes_")[1].split("_product_id")[0] + "_comment").parent().parent().nextAll('span:first').text(result.stock);
      $("#order_order_items_attributes_" + id.split("order_order_items_attributes_")[1].split("_product_id")[0] + "_comment").parent().parent().nextAll('span:last.span-cost-price').text(result.cost);
      $('#order_order_items_attributes_' + id.split('order_order_items_attributes_')[1].split('_product_id')[0] + '_gst').val(result.gst);
      costUpdateReturnOrder();
      if (!isNaN($(".stock")[$(".stock").length-1].valueAsNumber))
      $("a.add_fields:not(.follow-ups)").trigger("click");
    },
    error: function() {
      window.alert('something wrong!');
    }
  });
};

set_sale_order_hscheme = function(value, id) {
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
      costUpdateReturnOrder();
      if (!isNaN($(".stock")[$(".stock").length-1].valueAsNumber))
      $("a.add_fields:not(.follow-ups)").trigger("click");
    },
    error: function() {
      window.alert('something wrong!');
    }
  });
};


// Before a save: drop the trailing blank line — the empty row a pick adds after
// itself — so its required product select does not block the submit. Only a
// new line row with no product/item picked goes, and never the only line (that
// would save an order with none): never a filled line, a saved one, or a
// follow-up row. It goes at once, not through cocoon's remove link, whose
// setTimeout ran after this click's validation had already refused the blank
// row, so every save took two clicks. (This used to click the page's last
// remove link whenever the last .quantity-price had no valueAsNumber; that is a
// text field, always NaN, so on a purchase order every save dropped the last
// line, and on edit destroyed it.)
function save_sale_order()
{
  var $picks = orderLinePicks(), $last = $picks.last();
  var $row = $last.closest(".nested-fields");
  if ($picks.length > 1 && !$last.val() && $row.find("a.remove_fields.dynamic").length)
    $row.remove();
}

// The product/item selects of the order's line rows still on screen (a removed
// saved line is only hidden), in row order.
function orderLinePicks()
{
  return $("select[id^='order_order_items_attributes_']").filter(function () {
    return /_(product|item)_id$/.test(this.id) && $(this).closest(".nested-fields").is(":visible");
  });
}

// A product (or item) may be on one line only: picking one another line already
// has clears this pick, says which line has it, and returns true so the
// select's onchange stops before its handler fills the row. Products and items
// are compared only among their own kind -- their ids are separate sequences.
function orderPickIsDuplicate(select)
{
  var value = select.value;
  if (!value) return false;
  var kind = /_item_id$/.test(select.id) ? '_item_id' : '_product_id';
  var picks = orderLinePicks().filter(function () { return this.id.slice(-kind.length) === kind; });
  var line = picks.index(picks.filter(function () { return this !== select && this.value === value; }).first());
  if (line < 0) return false;

  // Worded as the invoice forms' lineAlreadyHas (billing_totals.js), and raised
  // through the same toast (crm_toast.js), so both screens say it alike.
  var label = $(select).find('option:selected').text();
  $(select).val('').trigger('chosen:updated');
  var message = label + ' is already on line ' + (line + 1) + ' — change the quantity there.';
  if (typeof window.crmToast === 'function') window.crmToast(message, 'bad');
  else window.alert(message);
  picks.eq(line).closest('.nested-fields').find('.quantity-price').first().trigger('focus').trigger('select');
  return true;
}

// A purchase order line (the pos/orders purchase rows, plain and GST): picking
// a product or item fills that row's cost and sale price, and a quantity of 1
// when none was typed. set_cost / set_raw_cost, which these rows called, fill
// the purchase invoice's purchase_sale_detail_* fields and threw on an order row.
// Filling the last line opens the next one with its picker focused, as a sale
// pick does; save_sale_order drops it again if it is left blank.
function set_purchase_order_line(value, id)
{
  if (!value) return;
  var row = id.replace(/_(product|item)_id$/, '');
  var item = /_item_id$/.test(id);
  $.ajax({
    type: 'GET',
    contentType: 'application/json; charset=utf-8',
    url: item ? '/items/get_item_data' : '/products/get_product_data',
    data: item ? { item_id: value } : { product_id: value, transaction_type: 'purchase' },
    dataType: 'json',
    success: function(result) {
      $('#' + row + '_cost_price').val(result.cost);
      $('#' + row + '_sale_price').val(result.sale);
      if ($('#' + row + '_quantity').val() === '') $('#' + row + '_quantity').val(1);
      // A GST order's row: the product's GST %, or 0 for an item, which has
      // none to give (the field is required, so blank would hold the save).
      var $gst = $('#' + row + '_gst');
      if ($gst.length && $gst.val() === '') $gst.val(result.gst !== undefined && result.gst !== null ? result.gst : 0);
      costUpdateReturnOrder();
      if (orderLinePicks().last().attr('id') === id)
        $('#' + id).closest('.crm-lineitems').children('.links').find('a.add_fields').first().click();
    },
    error: function() {
      window.alert('something wrong!');
    }
  });
}



$(document).on("click",".return_order.remove_fields.existing",function(){
    setTimeout(function(){
      costUpdateReturnOrder();
    }, 70);
});

$(document).on("click",".return_order.remove_fields.dynamic",function(){
    setTimeout(function(){
      costUpdateReturnOrder();
    }, 70);
});

function commissionPercentageUpdateHscheme(){
  var i;
  var quantity = 0;
  var total_quantity = 0;
  var carriage = $("#purchase_sale_detail_carriage_perc_value").val()!= "" ? parseFloat($("#purchase_sale_detail_carriage_perc_value").val()) : 0
  var loading = $("#purchase_sale_detail_loading_perc_value").val()!= "" ? parseFloat($("#purchase_sale_detail_loading_perc_value").val()) : 0
  for (i = 0; i < $(".cost-price").length; i++) {
    if($("#"+$(".quantity-price")[i].id).parent().parent().parent().css("display")!='none' && !isNaN(parseFloat($(".cost-price")[i].value)) && !isNaN(parseFloat($(".quantity-price")[i].value)) && !isNaN(parseFloat($(".discount-price")[i].value)) && !isNaN(parseFloat($("#purchase_sale_detail_total_bill").val())))
    {
      quantity = (parseFloat($(".quantity-price")[i].value)).toFixed(2) != 'NaN' ? (parseFloat($(".quantity-price")[i].value)) : 0;
      total_quantity += quantity;
      var cost = (parseFloat($(".cost-price-fixed")[i].value)).toFixed(2) != 'NaN' ? (parseFloat($(".cost-price-fixed")[i].value)) : 0;
      $(".cost-price")[i].value = (cost-(((carriage*cost)/(100))+((loading*cost)/(100))));
    }
  }

  var total_cost = $("#purchase_sale_detail_total_bill").val()
  var commission_perc = (carriage*total_cost)/100
  var loading_perc = (loading*total_cost)/100
  $("#purchase_sale_detail_carriage").val(commission_perc)
  $("#purchase_sale_detail_loading").val(loading_perc)
}


function commissionPercentageUpdateSalesman(){
  var i;
  var quantity = 0;
  var total_quantity = 0;
  var actual_cost_per_unit = document.getElementById("cost_per_unit_salesman").querySelector("input").value;
  var expenseTotal = $("#expense_total").text() != "" ? parseFloat($("#expense_total").text()) : 0

  var carriage = $("#purchase_sale_detail_carriage_perc_value").val()!= "" ? parseFloat($("#purchase_sale_detail_carriage_perc_value").val()) : 0
  var loading = $("#purchase_sale_detail_loading_perc_value").val()!= "" ? parseFloat($("#purchase_sale_detail_loading_perc_value").val()) : 0
  for (i = 0; i < $(".cost-price").length; i++) {
    if($("#"+$(".quantity-price")[i].id).parent().parent().parent().css("display")!='none' && !isNaN(parseFloat($(".cost-price")[i].value)) && !isNaN(parseFloat($(".quantity-price")[i].value)) && !isNaN(parseFloat($(".discount-price")[i].value)) && !isNaN(parseFloat($("#purchase_sale_detail_total_bill").val())))
    {
      quantity = (parseFloat($(".quantity-price")[i].value)).toFixed(2) != 'NaN' ? (parseFloat($(".quantity-price")[i].value)) : 0;
      total_quantity += quantity;
      var cost = (parseFloat($(".cost-price-fixed")[i].value)).toFixed(2) != 'NaN' ? (parseFloat($(".cost-price-fixed")[i].value)) : 0;
      var expense_per_unit = expenseTotal/total_quantity
      var total_profit = cost - actual_cost_per_unit - expense_per_unit
      $(".cost-price")[i].value = (cost-(((carriage*total_profit)/(100))+((loading*total_profit)/(100))));
    }
  }

  var total_cost = $("#purchase_sale_detail_total_bill").val()
  var total_actual_cost = (actual_cost_per_unit*total_quantity)
  var overall_total_profit = (parseFloat(total_cost) - total_actual_cost - expenseTotal)

  var commission_perc = (carriage*overall_total_profit)/100
  var loading_perc = (loading*overall_total_profit)/100
  $("#purchase_sale_detail_carriage").val(commission_perc)
  $("#purchase_sale_detail_loading").val(loading_perc)
}



function commissionPriceUpdateHscheme(){

  var i;
  var quantity = 0;
  var total_quantity = 0;
  var carriage=$("#purchase_sale_detail_carriage_price_value").val()!= "" ? parseFloat($("#purchase_sale_detail_carriage_price_value").val()) : 0
  var loading=$("#purchase_sale_detail_loading_price_value").val()!= "" ? parseFloat($("#purchase_sale_detail_loading_price_value").val()) : 0
  for (i = 0; i < $(".cost-price").length; i++) {
    if($("#"+$(".quantity-price")[i].id).parent().parent().parent().css("display")!='none' && !isNaN(parseFloat($(".cost-price")[i].value)) && !isNaN(parseFloat($(".quantity-price")[i].value)) && !isNaN(parseFloat($(".discount-price")[i].value)) && !isNaN(parseFloat($("#purchase_sale_detail_total_bill").val())))
    {
      quantity = (parseFloat($(".quantity-price")[i].value)).toFixed(2) != 'NaN' ? (parseFloat($(".quantity-price")[i].value)) : 0;
      total_quantity += quantity;
      var cost = (parseFloat($(".cost-price-fixed")[i].value)).toFixed(2) != 'NaN' ? (parseFloat($(".cost-price-fixed")[i].value)) : 0;
      var total_cost = $("#purchase_sale_detail_total_bill").val()
      $(".total-cost-price")[i].value = (total_cost-(carriage+loading)).toFixed(2);
      var c_value =  $(".total-cost-price")[i].value
      $(".cost-price")[i].value = (c_value/quantity).toFixed(2);
    }
  }

  $("#purchase_sale_detail_carriage").val(carriage)
  $("#purchase_sale_detail_loading").val(loading)
}



function commissionPriceUpdateSalesman(){
  var i;
  var quantity = 0;
  var total_quantity = 0;
  var carriage=$("#purchase_sale_detail_carriage_price_value").val()!= "" ? parseFloat($("#purchase_sale_detail_carriage_price_value").val()) : 0
  var loading=$("#purchase_sale_detail_loading_price_value").val()!= "" ? parseFloat($("#purchase_sale_detail_loading_price_value").val()) : 0
  for (i = 0; i < $(".cost-price").length; i++) {
    if($("#"+$(".quantity-price")[i].id).parent().parent().parent().css("display")!='none' && !isNaN(parseFloat($(".cost-price")[i].value)) && !isNaN(parseFloat($(".quantity-price")[i].value)) && !isNaN(parseFloat($(".discount-price")[i].value)) && !isNaN(parseFloat($("#purchase_sale_detail_total_bill").val())))
    {
      quantity = (parseFloat($(".quantity-price")[i].value)).toFixed(2) != 'NaN' ? (parseFloat($(".quantity-price")[i].value)) : 0;
      total_quantity += quantity;
      var cost = (parseFloat($(".cost-price-fixed")[i].value)).toFixed(2) != 'NaN' ? (parseFloat($(".cost-price-fixed")[i].value)) : 0;
      var total_cost = $("#purchase_sale_detail_total_bill").val()
      $(".total-cost-price")[i].value = (total_cost-(carriage+loading)).toFixed(2);
      var c_value =  $(".total-cost-price")[i].value
      $(".cost-price")[i].value = (c_value/quantity).toFixed(2);
    }
  }

  $("#purchase_sale_detail_carriage").val(carriage)
  $("#purchase_sale_detail_loading").val(loading)
}