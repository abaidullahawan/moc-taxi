/*
  Invoice arithmetic for the Tailwind shell.
  ==========================================

  The purchase / sale / return forms are totalled by a family of functions that
  live in app/assets/javascripts/common.js. That file reaches a page only through
  application.js's `require_tree .`, i.e. only on the BOOTSTRAP shell. This shell
  loads dashboard_compat.js instead, and that shim cannot stand in for them: they
  use real jQuery's `:first` pseudo-selector, `.nextAll()`, chained `.parent()`
  walks and the positional indexing of matched sets, none of which the shim
  implements. Registered on this shell without them, the forms throw
  "costUpdateReturn is not defined" on every keystroke and every running total
  stays 0.00 — an invoice form that cannot add up.

  This is that arithmetic, ported to vanilla DOM. It is a PORT, not a rewrite:
  every formula, every rounding step and every element it reads or writes is the
  same as in common.js, so a form served from either shell computes the same
  numbers. The jQuery idioms map as:

    $(sel)[i]                        -> all(sel)[i]
    $(sel).length                    -> all(sel).length
    $("#"+id).parent().parent()...   -> climb(el, n)
    .nextAll('span:first')           -> nextSpan(el)
    $(x).text(v) / .html(v)          -> setText(sel, v)
    $.ajax({...})                    -> fetch(...)

  Only the functions the two converted forms actually call are here. The rest of
  common.js (~2,600 lines of unrelated screens) is deliberately NOT ported.

  Guarded so it is inert unless an invoice form is on the page, and every global
  is assigned only if nothing already defines it — on the Bootstrap shell
  common.js wins and this file must not shadow it.
*/
(function () {
  'use strict';

  // Nothing on this page is an invoice or production form: define nothing,
  // cost nothing. #production_cost_price is the production formula form
  // (productions#new/#edit), which is totalled by the same family of functions.
  if (!document.getElementById('purchase_sale_detail_total_bill') &&
      !document.querySelector('.purchase_sale_detail_total_bill') &&
      !document.getElementById('production_cost_price')) return;

  // --- tiny DOM helpers ----------------------------------------------------
  function all(sel) { return Array.prototype.slice.call(document.querySelectorAll(sel)); }
  function one(sel) { return document.querySelector(sel); }
  function byId(id) { return document.getElementById(id); }

  function val(sel) { var el = one(sel); return el ? el.value : ''; }
  function setVal(sel, v) { var el = one(sel); if (el) el.value = v; }

  // $(sel).text(v) writes to EVERY match, not just the first.
  // A node marked data-format="money" is display-only and gets "35,600.00";
  // everything else keeps the raw figure. Opt-in, because several forms that
  // share these writers re-parse the text with a bare parseFloat on load,
  // which reads "35,600.00" as 35.
  function setText(sel, v) {
    all(sel).forEach(function (el) {
      el.textContent = el.dataset.format === 'money' ? fmtMoney(v) : v;
    });
  }
  function text(sel) { var el = one(sel); return el ? el.textContent : ''; }

  // Display-only money format ("-112,199.00"). Every reader of a node written
  // this way must strip commas before parseFloat — the balance and remaining
  // readers below do.
  function fmtMoney(n) {
    var num = parseFloat(n);
    if (isNaN(num)) return String(n);
    return num.toLocaleString(undefined, { minimumFractionDigits: 2, maximumFractionDigits: 2 });
  }

  // $(el).parent().parent()... — climb n levels.
  function climb(el, n) {
    var node = el;
    for (var i = 0; i < n && node; i++) node = node.parentElement;
    return node;
  }

  // .nextAll('span:first') — the first <span> after this element among its
  // following siblings.
  function nextSpan(el) {
    var node = el && el.nextElementSibling;
    while (node) {
      if (node.tagName === 'SPAN') return node;
      node = node.nextElementSibling;
    }
    return null;
  }

  // jQuery's .css("display") returns the COMPUTED value, so a row hidden by a
  // parent or a stylesheet counts as hidden too — not just an inline style.
  function isHidden(el) {
    if (!el) return false;
    return window.getComputedStyle(el).display === 'none';
  }

  // "Is the row this input belongs to hidden?"
  //
  // common.js asks that by climbing a FIXED number of parents
  // (.parent().parent().parent()) and testing display on whatever it lands on.
  // That is what made the markup un-redesignable: adding or removing a single
  // wrapper silently changes which element is tested, and a row that is really
  // visible starts being skipped — the invoice quietly stops counting a line.
  //
  // The question is structural, not positional: cocoon marks every removed row
  // by hiding its .nested-fields wrapper (and ticking _destroy). So walk UP to
  // the nearest row container and test THAT, falling back to the old fixed
  // depth only when no such container exists. Same answer on the old markup,
  // and it keeps answering correctly when the markup is rebuilt.
  function rowHidden(el, fallbackDepth) {
    if (!el) return false;
    var row = el.closest('.nested-fields, [data-line-row], tr');
    if (!row) row = climb(el, fallbackDepth);
    if (!row) return false;
    // A line of the invoice a return is made from, left unticked, is not on
    // the return ("Lines picked from the invoice").
    if (row.hasAttribute('data-line-skipped')) return true;
    // A row cocoon has removed is hidden AND flagged; either is conclusive.
    var destroy = row.querySelector('input[name*="_destroy"]');
    if (destroy && (destroy.value === '1' || destroy.value === 'true')) return true;
    return isHidden(row);
  }

  function num(v) { return parseFloat(v); }
  // parseFloat("") is NaN, and the Discount / GST boxes render empty on a new
  // invoice. common.js guards these same reads with `|| 0` (a blank Discount
  // otherwise turned every total into "NaN" on the first keystroke); num0 is
  // that guard, kept in step with it.
  function num0(v) { return parseFloat(v) || 0; }

  // --- vaToFloat -----------------------------------------------------------
  // Returns a STRING fixed to 2dp, exactly as common.js does. Several callers
  // then parseFloat it again; that round-trip is preserved deliberately, because
  // it is what determines where the rounding lands.
  function vaToFloat(v) { return Number(parseFloat(v)).toFixed(2); }

  // --- saleOtherPaymentsCreditSum -----------------------------------------
  function saleOtherPaymentsCreditSum() {
    var shell = byId('sale_other_payments_shell') || byId('taxi_sale_other_payments_shell');
    if (!shell) return 0;
    var sum = 0;
    Array.prototype.forEach.call(
      // [credit] on the legacy voucher editor, [amount] on the split one.
      shell.querySelectorAll('input[type="number"][name*="[credit]"], input[type="number"][name*="[amount]"]'),
      function (input) {
        var v = parseFloat(input.value);
        if (!isNaN(v) && v > 0) sum += v;
      }
    );
    return sum;
  }

  // --- updateLedgerCreditLimitRemaining ------------------------------------
  // Already vanilla in common.js. Only defined here if that copy is absent.
  function updateLedgerCreditLimitRemaining() {
    if (typeof window.updateLedgerCreditLimitRemaining === 'function' &&
        window.updateLedgerCreditLimitRemaining !== updateLedgerCreditLimitRemaining) {
      return window.updateLedgerCreditLimitRemaining();
    }
    var row = one('.ledger-user-credit-limit-row');
    if (!row) return;
    row.style.display = '';
    var limit = window.ledgerUserCreditLimit;
    var limitNum = (limit == null || limit === '')
      ? NaN : parseFloat(String(limit).replace(/,/g, ''));
    var capEl = byId('ledger_user_credit_limit_cap');
    var remEl = byId('ledger_user_credit_limit_remaining');
    if (isNaN(limitNum) || limitNum <= 0) {
      if (capEl) capEl.textContent = 'Not set';
      if (remEl) { remEl.textContent = '—'; remEl.classList.remove('text-danger'); }
      return;
    }
    if (capEl) capEl.textContent = limitNum.toFixed(2);

    // Same rule as common.js and SysUser#credit_limit_exceeded_message_for:
    // the balance (credit - debit) may not go below -limit, so the headroom is
    // balance + limit, less what this voucher leaves unpaid. This port had it
    // as limit - balance, which showed a customer owing 120,000 against a
    // 500,000 limit as having 620,000 left instead of 380,000. A purchase does
    // not draw on the party's credit.
    var bal = parseFloat(String(text('#sys_user_balance')).replace(/,/g, ''));
    if (isNaN(bal)) bal = 0;
    var remaining;
    var txEl = byId('purchase_sale_detail_transaction_type');
    if (txEl) {
      var inOut = val('.inward-outward-field');
      if (txEl.value === 'Purchase' || inOut === 'InWard' || inOut === 'OutWard') {
        if (remEl) { remEl.textContent = 'Unlimited'; remEl.classList.remove('text-danger'); }
        return;
      }
      var firstRemaining = all('.purchase_sale_detail_amount')[0];
      var unpaid = parseFloat(String(firstRemaining ? firstRemaining.textContent : '').replace(/,/g, ''));
      if (isNaN(unpaid)) unpaid = 0;
      remaining = bal + limitNum - unpaid;
    } else {
      var credit = num0(val('.credit'));
      var debit  = num0(val('.debit'));
      remaining = bal + limitNum + credit - debit;
    }
    if (remEl) {
      remEl.textContent = remaining.toFixed(2);
      remEl.classList.toggle('text-danger', remaining < 0);
    }
  }

  // --- newBalancePurchaseSaleDetails ---------------------------------------
  // Balance is credit - debit. What a purchase leaves unpaid is owed TO the
  // party (credit, +); what a sale leaves unpaid is owed BY them (debit, -).
  // common.js has both branches; this port had only the purchase one, so on a
  // sale the New balance tile was never written and stayed at 0.00.
  function newBalancePurchaseSaleDetails() {
    var txType = val('#purchase_sale_detail_transaction_type');
    var inOut  = val('.inward-outward-field');
    var oldBalance = parseFloat(String(text('#sys_user_balance')).replace(/,/g, ''));
    // .first() — the FIRST match only, which matters because the class is on
    // both the header tile and the footer row.
    var firstRemaining = all('.purchase_sale_detail_amount')[0];
    var remaining = parseFloat(String(firstRemaining ? firstRemaining.textContent : '').replace(/,/g, ''));
    if (isNaN(oldBalance)) oldBalance = 0;
    if (isNaN(remaining)) remaining = 0;
    // Editing a saved voucher: the balance already holds it (and its later
    // payments), and the tile adds it again as it now stands. Take off what it
    // held as saved, while the party is still the saved one. The form says how
    // much (_form.html.erb, data-saved-effect); a new voucher has none.
    var balEl = byId('sys_user_balance');
    if (balEl && balEl.dataset.savedEffect) {
      var party = byId(balEl.dataset.partyField);
      if (!party || String(party.value) === balEl.dataset.savedParty) {
        oldBalance -= num0(balEl.dataset.savedEffect);
      }
    }
    // Remaining is already net of those later payments (remaingUpdateAmount),
    // as the saved figure is, so an unchanged edit comes back to the balance.
    var purchaseSide = txType === 'Purchase' || inOut === 'InWard' || inOut === 'OutWard';
    setText('.newBalance1', vaToFloat(purchaseSide ? oldBalance + remaining : oldBalance - remaining));
  }

  // --- remaingUpdate -------------------------------------------------------
  function remaingUpdate() {
    var totalBill = val('#purchase_sale_detail_total_bill') !== ''
      ? vaToFloat(val('#purchase_sale_detail_total_bill')) : 0;
    var discountPrice = val('#purchase_sale_detail_discount_price') !== ''
      ? vaToFloat(val('#purchase_sale_detail_discount_price')) : 0;
    setText('.purchase_sale_discount_amount', vaToFloat(totalBill - discountPrice));
  }

  // --- remaingUpdateAmount -------------------------------------------------
  function remaingUpdateAmount() {
    var totalBill = val('#purchase_sale_detail_total_bill') !== ''
      ? vaToFloat(val('#purchase_sale_detail_total_bill')) : 0;
    var discountPrice = val('#purchase_sale_detail_discount_price') !== ''
      ? vaToFloat(val('#purchase_sale_detail_discount_price')) : 0;
    var finalDiscountAmount = vaToFloat(totalBill - discountPrice);
    var totalAmount = val('#purchase_sale_detail_amount') !== ''
      ? vaToFloat(val('#purchase_sale_detail_amount')) : 0;

    var baseTotal = parseFloat(finalDiscountAmount);
    var baseRemaining = baseTotal - parseFloat(totalAmount);
    var depositSum = saleOtherPaymentsCreditSum();

    if (byId('sale_other_payments_shell') || byId('taxi_sale_other_payments_shell')) {
      setText('.sale_other_payments_total_display, .taxi_sale_other_payments_total_display', vaToFloat(depositSum));
      /* Total column = voucher Paid Amount + deposit debits (other payments); not bill + deposits */
      setText('.purchase_sale_discount_amount', vaToFloat(parseFloat(totalAmount) + depositSum));
      setText('.purchase_sale_detail_amount', vaToFloat(baseRemaining - depositSum));
    } else {
      setText('.purchase_sale_discount_amount', finalDiscountAmount);
      setText('.purchase_sale_detail_amount', vaToFloat(baseRemaining));
    }
    newBalancePurchaseSaleDetails();
    // The headroom depends on what this voucher leaves unpaid, so it follows the
    // bill as it is typed (common.js re-runs it the same way).
    updateLedgerCreditLimitRemaining();
  }

  // --- costUpdate ----------------------------------------------------------
  function costUpdate() {
    var carriage = parseFloat(val('#purchase_sale_detail_carriage'));
    var loading  = parseFloat(val('#purchase_sale_detail_loading'));
    setVal('#purchase_sale_detail_total_bill', Number(carriage + loading).toFixed(2));
    setText('.purchase_sale_detail_total_bill', val('#purchase_sale_detail_total_bill'));

    var costs = all('.cost-price');
    var qtys  = all('.quantity-price');
    var discs = all('.discount-price');
    var totalCosts = all('.total-cost-price');

    for (var i = 0; i < costs.length; i++) {
      // The original climbed three parents off the quantity input and asked
      // whether THAT was display:none — the row wrapper.
      if (!rowHidden(qtys[i], 3) &&
          !isNaN(num(costs[i].value)) && !isNaN(num(qtys[i].value)) &&
          !isNaN(num(discs[i] && discs[i].value)) &&
          !isNaN(num(val('#purchase_sale_detail_total_bill')))) {
        setVal('#purchase_sale_detail_total_bill',
          Number((num(costs[i].value) * num(qtys[i].value)) + num(val('#purchase_sale_detail_total_bill'))).toFixed(2));
        setText('.purchase_sale_detail_total_bill', val('#purchase_sale_detail_total_bill'));
        setVal('#purchase_sale_detail_discount_price',
          num(discs[i].value) + num(val('#purchase_sale_detail_discount_price')));
        if (totalCosts[i]) {
          totalCosts[i].value = Number(num(costs[i].value) * num(qtys[i].value)).toFixed(2);
        }
        setVal('#total_price',
          Number((num(costs[i].value) * num(qtys[i].value)) + num(val('#purchase_sale_detail_total_bill'))).toFixed(2));
      }
    }
    remaingUpdate();
  }

  // The most a sale line may take, from its Stock box (.product-stock): the
  // figure it shows, or data-stock-limit where the line has one -- on an edit,
  // the stock now plus what the saved line already took, which the edit puts
  // back first. The box itself shows the stock saved with the line, as sold,
  // so capping at it kept an edit at the old stock however much came in since.
  function stockLimit(box) {
    var limit = box.getAttribute('data-stock-limit');
    return num(limit !== null && limit !== '' ? limit : box.textContent);
  }

  // The cap a pick of +productId+ gives a line's Stock box: the product's stock
  // now, plus what the saved line holds of it (data-held-product/-qty). With
  // branches, what it holds goes back to the branch it was saved in
  // (data-held-branch), so it counts only while the voucher is in that one.
  function pickedStockLimit(box, productId, stock) {
    var heldBranch = box ? box.getAttribute('data-held-branch') : null;
    var sameBranch = !heldBranch || !branchId() || heldBranch === branchId();
    var held = box && sameBranch && box.getAttribute('data-held-product') === String(productId)
      ? num0(box.getAttribute('data-held-qty')) : 0;
    return num(stock) + held;
  }

  // A sale line's Stock box, cap and hover for +stock+ of +productId+, as a
  // pick (set_sale) or a change of branch (refreshBranchLineStock) gives it.
  function paintLineStock(spans, productId, stock) {
    var limit = pickedStockLimit(spans.stock, productId, stock);
    if (spans.stock) {
      spans.stock.textContent = stock;
      spans.stock.setAttribute('data-stock-limit', isNaN(limit) ? '' : limit);
    }
    if (spans.now) spans.now.textContent = fmtStock(stock);
    if (spans.max) spans.max.textContent = limit > num(stock) ? fmtStock(limit) : '';
    return limit;
  }

  // --- costUpdateReturn ----------------------------------------------------
  // The main total. Two passes: the ADD side (.cost-price rows, which increase
  // the bill) and the RETURN side (.cost-price-return rows, which reduce it).
  function costUpdateReturn() {
    var carriage = val('#purchase_sale_detail_carriage') !== '' ? parseFloat(val('#purchase_sale_detail_carriage')) : 0;
    var loading  = val('#purchase_sale_detail_loading')  !== '' ? parseFloat(val('#purchase_sale_detail_loading'))  : 0;
    setVal('#purchase_sale_detail_total_bill', Number(carriage + loading).toFixed(2));
    setText('.purchase_sale_detail_total_bill', val('#purchase_sale_detail_total_bill'));

    var costs   = all('.cost-price');
    var qtys    = all('.quantity-price');
    var stocks  = all('.product-stock');
    var stockIn = all('.stock');
    var extras  = all('.extra-quantity');
    var sales   = all('.sale-price');
    var totSale = all('.total-sale-price');
    var discs   = all('.discount-price');
    var gstTot  = all('.gst-total');
    var gstPer  = all('.gst-per');
    var totCost = all('.total-cost-price');

    var i, packPrice, quantityPrice, costPrice, gst, gstAmount,
        totalBill, discountPrice, detailDiscountPrice, salePrice, stock;

    for (i = 0; i < costs.length; i++) {
      // FOUR parents here (the add side nests one level deeper than costUpdate's
      // three) — preserved exactly, since it decides whether a row counts.
      if (!rowHidden(qtys[i], 4) &&
          !isNaN(num(costs[i].value)) && !isNaN(num(qtys[i].value)) &&
          !isNaN(num(val('#purchase_sale_detail_total_bill')))) {

        // Clamp the quantity to the stock on hand, except on Batha and except
        // on a sale return (where you are giving stock back, not taking it).
        // The split sale return names itself in #voucher_type; #sale-return
        // is the legacy form's, so the split one was clamped to stock.
        if (val('#pos_setting_sys_type') !== 'Batha' && stocks.length > 0) {
          var limit = stocks[i] ? stockLimit(stocks[i]) : NaN;
          if (limit < num(qtys[i].value) && limit > 0 &&
              val('#sale-return') !== 'SaleReturn' && val('#voucher_type') !== 'SaleReturn') {
            qtys[i].value = fmtQty(limit);
          }
        }

        packPrice = 1;
        quantityPrice = num(qtys[i].value);

        if (stockIn.length > 0 && stockIn[i]) {
          var sib = nextSpan(climb(stockIn[i], 2));
          var sibVal = sib ? num(sib.textContent) : NaN;
          stock = sibVal > 0 ? sibVal : 0;
          if (extras[i]) extras[i].value = (stock - quantityPrice);
        }

        costPrice = num(costs[i].value);
        gstAmount = 0;
        gst = 0;

        if (sales.length > 0 && sales[i]) {
          salePrice = num(sales[i].value);
          if (totSale[i]) {
            totSale[i].value = Number(salePrice * (quantityPrice * packPrice)).toFixed(2);
          }
        }

        totalBill = num(val('#purchase_sale_detail_total_bill'));
        discountPrice = num0(discs[i] && discs[i].value);
        detailDiscountPrice = num0(val('#purchase_sale_detail_discount_price'));

        if (gstTot[i] !== undefined) {
          gst = num0(gstPer[i] && gstPer[i].value);
          gstTot[i].value = Number(
            (Number(costPrice * (quantityPrice * packPrice)).toFixed(2) / 100) * gst
          ).toFixed(2);
          gstAmount = num(gstTot[i].value);
        }

        setVal('#purchase_sale_detail_discount_price', discountPrice + detailDiscountPrice);
        setVal('#purchase_sale_detail_total_bill',
          Number((costPrice * quantityPrice * packPrice) + totalBill + gstAmount).toFixed(2));
        setText('.purchase_sale_detail_total_bill', val('#purchase_sale_detail_total_bill'));
        if (totCost[i]) {
          totCost[i].value = Number(costPrice * (quantityPrice * packPrice)).toFixed(2);
        }
        // NB: the original adds a NUMBER to the total_bill STRING here, so this
        // is string concatenation, not arithmetic, and #total_price ends up
        // holding e.g. "1200.005600.00". Preserved rather than "fixed": nothing
        // reads #total_price back, and changing it would make this port compute
        // something the Bootstrap shell does not.
        setVal('#total_price',
          Number((costPrice * quantityPrice * packPrice) + val('#purchase_sale_detail_total_bill')).toFixed(2));
      }
    }

    var costsR = all('.cost-price-return');
    var qtysR  = all('.quantity-price-return');
    var discsR = all('.discount-price-return');
    var totCostR = all('.total-cost-price-return');

    for (i = 0; i < costsR.length; i++) {
      // THREE parents on the return side.
      if (!rowHidden(qtysR[i], 3) &&
          !isNaN(num(costsR[i].value)) && !isNaN(num(qtysR[i].value)) &&
          !isNaN(num(val('#purchase_sale_detail_total_bill')))) {
        packPrice = 1;
        quantityPrice = num(qtysR[i].value);
        costPrice = num(costsR[i].value);
        totalBill = num(val('#purchase_sale_detail_total_bill'));
        discountPrice = num0(discsR[i] && discsR[i].value);
        detailDiscountPrice = num0(val('#purchase_sale_detail_discount_price'));
        setVal('#purchase_sale_detail_discount_price',
          Number(discountPrice + detailDiscountPrice).toFixed(2));
        setVal('#purchase_sale_detail_total_bill',
          Number(totalBill - (costPrice * quantityPrice * packPrice)).toFixed(2));
        setText('.purchase_sale_detail_total_bill', val('#purchase_sale_detail_total_bill'));
        if (totCostR[i]) {
          totCostR[i].value = Number(costPrice * (quantityPrice * packPrice)).toFixed(2);
        }
        setVal('#total_price',
          Number((costPrice * quantityPrice * packPrice) + val('#purchase_sale_detail_total_bill')).toFixed(2));
      }
    }

    remaingUpdateAmount();
  }

  // --- set_cost / set_raw_cost / set_sys_user_balance ----------------------
  // $.ajax GETs returning JSON, rewritten with fetch. Same URLs, same params,
  // same fields written back.
  function getJSON(url, params) {
    var qs = new URLSearchParams(params).toString();
    return fetch(url + '?' + qs, {
      credentials: 'same-origin',
      headers: { 'Accept': 'application/json', 'X-Requested-With': 'XMLHttpRequest' }
    }).then(function (r) { return r.ok ? r.json() : Promise.reject(r.status); });
  }

  function postJSON(url, params) {
    var meta = one('meta[name="csrf-token"]');
    return fetch(url, {
      method: 'POST',
      credentials: 'same-origin',
      headers: {
        'Accept': 'application/json',
        'Content-Type': 'application/x-www-form-urlencoded',
        'X-Requested-With': 'XMLHttpRequest',
        'X-CSRF-Token': meta ? meta.content : val('input[name="authenticity_token"]')
      },
      body: new URLSearchParams(params).toString()
    }).then(function (r) { return r.ok ? r.json() : Promise.reject(r.status); });
  }

  // The nested-attributes index is parsed out of the select's own id, exactly
  // as the original did, so the sibling fields of THAT row are the ones filled.
  function rowPrefix(id, suffix) {
    var parts = String(id).split('purchase_sale_detail_purchase_sale_items_attributes_');
    if (parts.length < 2) return null;
    return 'purchase_sale_detail_purchase_sale_items_attributes_' + parts[1].split(suffix)[0];
  }

  // The cost a pick fills in is the product's weighted average cost, which is
  // kept to 5 decimals (PurchaseItem#create_item_stock). Filled as it was, a
  // cost of 11.69338 read as 11.69 on the invoice while every total was worked
  // from the hidden digits: 500 x "11.69" came to 5,846.70, not 5,845.00, and
  // the GST and bill with it. Money is 2 decimals; the filled cost is too, so
  // the figure on the line is the one the totals use. A cost typed by hand is
  // left as typed.
  function moneyValue(v) {
    var n = num(v);
    return isNaN(n) ? v : Number(n.toFixed(2));
  }

  function fillRow(prefix, result) {
    var sale = byId(prefix + '_sale_price');
    var cost = byId(prefix + '_cost_price');
    var qty  = byId(prefix + '_quantity');
    var cmt  = byId(prefix + '_comment');
    if (sale) sale.value = result.sale;
    if (cost) cost.value = moneyValue(result.cost);
    if (qty)  qty.value = 1;
    if (cmt)  cmt.value = result.stock;
    // The Stock column of a Damage line (settlements _line_item_fields).
    var row = qty && qty.closest('.nested-fields, [data-line-row], tr');
    var stock = row && row.querySelector('.line-stock');
    if (stock) {
      var n = num(result.stock);
      stock.textContent = isNaN(n) ? '' : n.toLocaleString(undefined, { maximumFractionDigits: 2 });
    }
    var qtyType = row && row.querySelector('.line-quantity-type');
    if (qtyType) {
      var label = result.quantity_type || '';
      qtyType.textContent = label;
      qtyType.classList.toggle('is-empty', !label);
      qtyType.style.display = label ? '' : 'none';
    }
  }

  // A product marked "with serial" gets a row in Product warranties, preset to
  // that product, as the legacy screen did. The original clicked the Add link
  // and 70-100ms later wrote warranty_list into "the last .product_serial_no",
  // a hidden textarea. Both shells insert the row synchronously on the click,
  // so the row is found directly; and the list now fills the row's serial
  // picker (a <select>, sale side only) with what is still in stock.
  //
  // One row per product: picking the same product on a second line adds
  // quantity, not another serials box.
  function addSerialRow(productId, warrantyList) {
    var add = one('a.add_fields.new_warranty');
    if (!add) return;
    // On a sale outside MobileShop the section renders hidden until needed.
    var section = add.closest('[data-warranty-section]');
    if (section) section.hidden = false;

    var body = section && section.querySelector('[data-crm-nested-rows]');
    var rowsFor = function () {
      return Array.prototype.slice.call((body || document).querySelectorAll('.product-warranty-row'))
        .filter(function (r) { return !r.hidden; });
    };
    var row = rowsFor().filter(function (r) {
      var s = r.querySelector('select[name$="[product_id]"]');
      return s && String(s.value) === String(productId);
    })[0];

    if (!row) {
      add.click();
      var rows = rowsFor();
      row = rows[rows.length - 1];
      if (!row) {
        // Legacy warranty markup (purchase_sale_details' own partial): the
        // list goes into its hidden .product_serial_no textarea, as before.
        var legacy = all('.product_serial_no');
        if (legacy.length) legacy[legacy.length - 1].textContent = warrantyList || '';
        return;
      }
      // Opened here, not by hand: pruneSerialRows may take it away again.
      row.setAttribute('data-auto-serials', '');
      var productSel = row.querySelector('select[name$="[product_id]"]');
      if (productSel) {
        productSel.value = productId;
        // Marked first, so the row's own product-change listener below does
        // not fetch the list this call is about to fill.
        row.dataset.serialsFor = String(productId);
        productSel.dispatchEvent(new Event('change', { bubbles: true }));
      }
    }

    fillSerialPicker(row, warrantyList);
    updateSerialCount(row);
  }

  // A duplicated purchase or sale ([data-open-serial-rows]) opens on its
  // original's lines, which nobody picked, so the rows a pick opens are opened
  // here: one per product tracked by serial number (its option carries
  // data-serial), its Serials box empty -- a serial is on one voucher only, so
  // none is copied. A sale's row lists the product's in-stock serials, as on a
  // pick. Not for a return line.
  function openSerialRowsForLines() {
    if (!one('[data-warranty-section][data-open-serial-rows]')) return;
    var sale = val('#voucher_type') === 'Sale';
    var opened = {};
    all('[data-line-row]').forEach(function (line) {
      if (lineGone(line)) return;
      var sel = line.querySelector('select[name$="[product_id]"]');
      var opt = sel && sel.options[sel.selectedIndex];
      if (!opt || !opt.value || !opt.hasAttribute('data-serial') || opened[opt.value]) return;
      var type = line.querySelector('[name$="[purchase_sale_type]"]');
      if (type && type.value === 'Return_type') return;
      opened[opt.value] = true;
      var productId = opt.value;
      if (!sale) { addSerialRow(productId, ''); return; }
      getJSON('/products/get_product_data', { product_id: productId, transaction_type: 'sale', branch_id: branchId() })
        .then(function (result) { addSerialRow(productId, result.warranty_list); })
        .catch(function () { addSerialRow(productId, ''); });
    });
    updateSerialCounts();
  }

  // Refill a row's serial picker with warranty_list (one serial per line),
  // leaving out any already typed or picked into a Serials box.
  function fillSerialPicker(row, warrantyList) {
    var picker = row.querySelector('select[data-serial-picker]');
    if (!picker) return;
    var taken = takenSerials();
    var seen = {};
    while (picker.options.length > 1) picker.remove(1);
    String(warrantyList || '').split(/\r?\n/).forEach(function (s) {
      s = s.trim();
      if (!s || seen[s] || taken[s.toUpperCase()]) return;
      seen[s] = true;
      picker.add(new Option(s, s));
    });
    picker.options[0].text = picker.options.length > 1 ? 'Pick an in-stock serial' : 'No serials in stock';
    picker.dispatchEvent(new Event('change', { bubbles: true }));
  }

  // --- Line limits, checked as they are typed -------------------------------
  // A line field can carry a limit the browser only enforces on submit: the
  // sale price's min is the product's cost (set_sale). So a price below cost
  // was reported only once Save was pressed. It is checked on every keystroke
  // now — the field is marked and the reason shown under it — and Save is
  // still refused while it stands.
  //
  // The sale price's message leaves the figure out on purpose: the screen often
  // faces the customer, so the cost is shown only on hover (.crm-line-stock-cost).
  function checkLineLimit(input) {
    var field = input.closest('.crm-line-field');
    if (!field) return;
    input.setCustomValidity('');
    var v = input.validity;
    var msg = '';
    if (v.rangeUnderflow && /_sale_price$/.test(input.id)) {
      msg = 'Below the cost price.';
      input.setCustomValidity(msg);
    } else if (v.rangeUnderflow || v.rangeOverflow || v.badInput || v.stepMismatch) {
      msg = input.validationMessage;
    }
    input.classList.toggle('is-invalid', !!msg);

    var note = field.querySelector('.crm-line-error');
    if (msg && !note) {
      note = document.createElement('span');
      note.className = 'crm-line-error';
      note.setAttribute('role', 'alert');
      field.appendChild(note);
    }
    if (note) {
      note.textContent = msg;
      note.hidden = !msg;
    }
  }

  // --- Serials on the voucher ------------------------------------------------
  // Helpers over the Product warranties rows' Serials boxes. Compared trimmed
  // and case-blind, as the server upcases serials when it reconciles stock.

  function serialLines(box) {
    return box.value.split(/\r?\n/).map(function (s) { return s.trim(); }).filter(Boolean);
  }

  // --- Phones: IMEI ------------------------------------------------------------
  // A product tracked by IMEI (data-serial-kind="imei" on its option, from
  // Product#imei?) keeps its units' IMEI 1 in the usual Serials box. On a
  // purchase each must be a real IMEI (imeiValid, as Imei.valid? on the
  // server), and under the box each phone entered gets optional inputs for
  // its other numbers (UNIT_FIELDS: IMEI 2, serial number, EID). Those are
  // written into the row's hidden unit_details field as JSON keyed by IMEI 1,
  // so they follow the phone if the box is reordered or tidied. Elsewhere, a
  // phone scanned by any of them comes back from the check as an alias, and
  // its IMEI 1 replaces it in the box.

  // Imei::UNIT_FIELDS, in the order the inputs are asked for.
  var UNIT_FIELDS = [
    { key: 'imei_2', label: 'IMEI 2', mode: 'numeric' },
    { key: 'device_serial', label: 'Serial no.', mode: 'text' },
    { key: 'eid', label: 'EID', mode: 'numeric' }
  ];

  function rowIsImei(row) {
    var sel = row && row.querySelector('select[name$="[product_id]"]');
    var opt = sel && sel.options[sel.selectedIndex];
    if (opt && opt.value) return opt.getAttribute('data-serial-kind') === 'imei';
    return !!row && row.getAttribute('data-serial-kind') === 'imei';
  }

  // 15 digits with a valid Luhn check digit.
  function imeiValid(s) {
    if (!/^\d{15}$/.test(s)) return false;
    var sum = 0;
    for (var i = 0; i < 15; i++) {
      var d = +s.charAt(14 - i);
      if (i % 2 === 1) { d *= 2; if (d > 9) d -= 9; }
      sum += d;
    }
    return sum % 10 === 0;
  }

  function imeiProblem(s) {
    if (!/^\d{15}$/.test(s)) return 'not 15 digits';
    return imeiValid(s) ? '' : 'wrong check digit';
  }

  // An EID: 32 digits whose whole number leaves 1 when divided by 97 (ISO 7064
  // MOD 97-10, as Imei.eid_valid?). Taken digit by digit: 32 digits are past
  // what a JS number holds exactly.
  function eidProblem(s) {
    if (!/^\d{32}$/.test(s)) return 'not 32 digits';
    var r = 0;
    for (var i = 0; i < s.length; i++) r = (r * 10 + (+s.charAt(i))) % 97;
    return r === 1 ? '' : 'wrong check digits';
  }

  // Why +v+ cannot be this phone number, '' when it can (Imei.field_problem).
  function unitFieldProblem(key, v) {
    if (key === 'imei_2') return imeiProblem(v);
    if (key === 'eid') return eidProblem(v);
    return /^[A-Z0-9][A-Z0-9-]{3,39}$/.test(v) ? '' : 'not 4-40 letters, digits or dashes';
  }

  // Wording, placeholder and generator for the row's product: a phone's box
  // takes IMEIs, and the running-number generator makes no sense for them.
  function syncRowKind(row) {
    var imei = rowIsImei(row);
    if (imei) row.setAttribute('data-serial-kind', 'imei'); else row.removeAttribute('data-serial-kind');
    var box = serialEntryBox(row);
    if (box) {
      box.placeholder = imei ? 'One IMEI per line (IMEI 1)' : 'One serial per line';
      box.setAttribute('aria-label', imei ? 'IMEIs, one per line' : 'Serials, one per line');
    }
    var gen = row.querySelector('[data-serial-gen]');
    if (gen) gen.hidden = imei;
    renderUnitInputs(row);
  }

  // { IMEI1: { imei_2:, device_serial:, eid: } } from the hidden unit_details
  // field. Its first shape, "IMEI1 IMEI2" lines, is read as IMEI 2s.
  function readUnitDetails(row) {
    var field = row.querySelector('input[data-unit-details-field]');
    var map = {};
    var text = field ? field.value.trim() : '';
    if (!text) return map;
    var raw = null;
    try { raw = JSON.parse(text); } catch (err) { raw = null; }
    if (raw && typeof raw === 'object') {
      Object.keys(raw).forEach(function (first) {
        var fields = raw[first] || {};
        map[first.toUpperCase()] = {};
        UNIT_FIELDS.forEach(function (f) {
          if (fields[f.key]) map[first.toUpperCase()][f.key] = String(fields[f.key]).toUpperCase();
        });
      });
      return map;
    }
    text.split(/\r?\n/).forEach(function (line) {
      var parts = line.trim().split(/[\s,\/]+/);
      if (parts[0] && parts[1]) map[parts[0].toUpperCase()] = { imei_2: parts[1].toUpperCase() };
    });
    return map;
  }

  // The inputs back into the hidden field, in the box's order.
  function writeUnitDetails(row) {
    var field = row.querySelector('input[data-unit-details-field]');
    if (!field) return;
    var out = {};
    var any = false;
    row.querySelectorAll('input[data-unit-for]').forEach(function (input) {
      var v = input.value.trim().toUpperCase();
      if (!v) return;
      var first = input.getAttribute('data-unit-for');
      (out[first] = out[first] || {})[input.getAttribute('data-unit-field')] = v;
      any = true;
    });
    field.value = any ? JSON.stringify(out) : '';
  }

  // A wrong number is marked and holds the save (setCustomValidity), as a
  // wrong serial in the box does.
  function checkUnitInput(input) {
    var v = input.value.trim().toUpperCase();
    var key = input.getAttribute('data-unit-field');
    var label = input.getAttribute('data-unit-label');
    var msg = '';
    if (v) {
      var problem = unitFieldProblem(key, v);
      if (problem) msg = label + ' ' + problem;
      else if (v === input.getAttribute('data-unit-for')) msg = label + ' is the same as IMEI 1';
    }
    input.setCustomValidity(msg);
    input.classList.toggle('is-invalid', !!msg);
    input.title = msg;
  }

  // Optional IMEI 2, serial and EID inputs for each phone in the box, rebuilt
  // only when the phones in the box change, so typing is never interrupted.
  function renderUnitInputs(row) {
    var list = row.querySelector('[data-unit-list]');
    if (!list) return;
    var box = serialEntryBox(row);
    var imei = rowIsImei(row);
    var phones = imei && box ? serialLines(box).map(function (s) { return s.toUpperCase(); }) : [];
    var key = phones.join('\n');
    list.hidden = !imei || !phones.length;
    if (list.dataset.for === key) return;
    list.dataset.for = key;

    var have = readUnitDetails(row);
    row.querySelectorAll('input[data-unit-for]').forEach(function (input) {
      var v = input.value.trim().toUpperCase();
      var first = input.getAttribute('data-unit-for');
      if (v) (have[first] = have[first] || {})[input.getAttribute('data-unit-field')] = v;
    });
    list.innerHTML = '';
    if (!phones.length) { writeUnitDetails(row); return; }

    var head = document.createElement('p');
    head.className = 'crm-unit-ids-head';
    head.textContent = 'Other numbers of each phone (optional)';
    list.appendChild(head);
    phones.forEach(function (first, i) {
      // Divs, not labels: .crm-form restyles every label as a caption. Each
      // input carries its own aria-label.
      var line = document.createElement('div');
      line.className = 'crm-unit-ids-row';
      var name = document.createElement('span');
      name.className = 'crm-unit-ids-first';
      name.textContent = first;
      line.appendChild(name);
      UNIT_FIELDS.forEach(function (f) {
        var input = document.createElement('input');
        input.type = 'text';
        input.className = 'crm-input crm-unit-ids-input';
        input.inputMode = f.mode;
        input.autocomplete = 'off';
        input.spellcheck = false;
        input.placeholder = f.label;
        input.setAttribute('data-unit-for', first);
        input.setAttribute('data-unit-field', f.key);
        input.setAttribute('data-unit-label', f.label);
        input.setAttribute('aria-label', f.label + ' of phone ' + (i + 1) + ', IMEI 1 ' + first);
        input.value = (have[first] || {})[f.key] || '';
        line.appendChild(input);
        checkUnitInput(input);
      });
      list.appendChild(line);
    });
    writeUnitDetails(row);
  }

  // Scans that ran together with no Enter between them: a phone's box splits a
  // run of digits into 15-digit IMEIs (the serial box's 3-character prefix
  // split would cut an IMEI wherever its first digits recur inside it).
  function splitImeiRuns(lines) {
    var out = [];
    lines.forEach(function (s) {
      if (/^\d{30,}$/.test(s) && s.length % 15 === 0) {
        for (var i = 0; i < s.length; i += 15) out.push(s.substr(i, 15));
      } else {
        out.push(s);
      }
    });
    return out;
  }

  // The Serials boxes that will post: a removed saved row is only hidden.
  function serialBoxes() {
    return all('.product-warranty-row').filter(function (r) { return !r.hidden; })
      .map(function (r) { return r.querySelector('textarea'); }).filter(Boolean);
  }

  // Every serial entered on the voucher, upper-cased, as a lookup.
  function takenSerials() {
    var taken = {};
    serialBoxes().forEach(function (box) {
      serialLines(box).forEach(function (s) { taken[s.toUpperCase()] = true; });
    });
    return taken;
  }

  // Take serials already entered somewhere out of every row's picker, so a
  // pick cannot put one on the voucher twice. Rendered pickers leave out only
  // their own row's serials.
  function dropTakenFromPickers() {
    var taken = takenSerials();
    all('.product-warranty-row select[data-serial-picker]').forEach(function (picker) {
      var dropped = false;
      for (var i = picker.options.length - 1; i > 0; i--) {
        if (taken[picker.options[i].value.toUpperCase()]) { picker.remove(i); dropped = true; }
      }
      if (!dropped) return;
      picker.selectedIndex = 0;
      if (picker.options.length === 1) picker.options[0].text = 'No serials in stock';
      // Repaints the custom dropdown; the value is blank, so the pick handler
      // returns straight away.
      picker.dispatchEvent(new Event('change', { bubbles: true }));
    });
  }

  // A purchase's or a sale's Serials box is required, but not on a row removed
  // for saving (hidden, _destroy ticked): its blank box would stop the submit.
  function syncSerialRequired() {
    all('.product-warranty-row textarea[data-serial-required]').forEach(function (box) {
      box.required = !box.closest('.product-warranty-row').hidden;
    });
  }

  // --- Serials, as the legacy screen took them --------------------------------
  // (purchase_sale_details/_product_warranties_fields with common.js's
  // warranty_generat and serail_number_validation.) On the warranty row of a
  // purchase, a sales invoice, a sale return or a purchase return — the box
  // carries data-serial-entry="purchase", "sale", "sale_return" or
  // "purchase_return":
  //   * The serials entered are counted against the quantity the lines carry
  //     for that product (the legacy row's two counters, red and green).
  //   * Enter (a scanner sends one after each serial), a pause after a scan
  //     or a paste (SERIAL_CHECK_PAUSE: a scanner set to send no Enter; a
  //     pause in typing by hand waits, see serialPauseChecks), leaving
  //     the box (change), a pick, changing the row's product and Save each
  //     check it: a serial entered twice, one on another row, one of another
  //     product and one already taken on another voucher are taken out, and
  //     the note under the box names each and why. Nothing refused is left
  //     in the box. The rest stay as entered (legacy blanked the whole box).
  //     Save waits for the check of what was typed since the last one
  //     (uncheckedSerialRows), and goes on only if nothing was taken out.
  //     Typed and not checked yet, a repeat or one refused before is listed
  //     under the box until the check takes it out. Enter also
  //     splits scans that ran together on the first serial's 3-character
  //     prefix, and leaves the cursor on a fresh line for the next scan.
  //     On a sale, a serial past the quantity is taken out the same way (a
  //     second scan on a quantity of 1), and the picker does not add one
  //     (saleSerialLimit). On a purchase, or after a sale's quantity is
  //     lowered (until the box is next checked), they stay: the count goes
  //     red and the save check (trackedSerialsComplete) says how many.
  //   * "Taken" is legacy's rule, asked of the server (SerialStock) so it
  //     sees every voucher on every tenant: a purchase may not take a serial
  //     another purchase already took, even one since sold (a serial is one
  //     unit); a sale takes only one of its product in stock -- one already
  //     sold, another product's or one never in stock (never bought, or
  //     mistyped) is taken out, each named as such; a sale return takes back
  //     only one its product was sold with and not returned yet, a purchase
  //     return sends back only one of its product in stock (legacy checked
  //     neither).
  //     The voucher being edited does not count against its own serials.
  //   * A purchase's Generate fills the box with prefix+From .. prefix+To,
  //     replacing what was there, as warranty_generat did.
  // Legacy said so with alert(); here it is a note under the box, so a
  // scanner is not interrupted.

  // How long the box waits after the last key before checking what was
  // typed or pasted: a scanner types a whole serial well inside it.
  var SERIAL_CHECK_PAUSE = 800;

  // Note an input in a Serials box as part of its run: the keys typed less
  // than SERIAL_SCAN_GAP apart, as a scanner types a serial (a hand cannot).
  // A key further from the one before starts a run; a paste or drop is one
  // on its own, its serials put in at once.
  function noteSerialInput(box, e) {
    var now = Date.now();
    if (!box.serialRun || now - (box.serialKeyAt || 0) >= SERIAL_SCAN_GAP) box.serialRun = { keys: 0, pasted: false };
    box.serialKeyAt = now;
    if (/^insertFrom(Paste|Drop)$/.test(e.inputType || '')) box.serialRun.pasted = true;
    else box.serialRun.keys += 1;
  }

  // Whether the pause after the last run checks the box: a scan
  // (SERIAL_SCAN_MIN or more keys) or a paste, so a scanner sending no Enter
  // still has a refused serial taken out. Typed by hand, each key is a run
  // of its own, and a pause is a serial half typed (a word at a time, read
  // off the label): checking it took the half out as not in stock. It waits
  // for Enter, leaving the box or Save, each of which still checks it.
  function serialPauseChecks(box) {
    var run = box.serialRun;
    return !!run && (run.pasted || run.keys >= SERIAL_SCAN_MIN);
  }

  // Why the server turned a serial down, per side, for the note.
  var SERIAL_REFUSED = {
    purchase: 'already purchased or sold',
    sale: 'already sold',
    sale_return: 'not sold, or already returned',
    purchase_return: 'not in stock',
    sale_settlement: 'not sold, or already returned',
    purchase_settlement: 'not in stock'
  };
  // A sale's serial its product never had in stock (SerialStock::NOT_IN_STOCK).
  var SERIAL_UNSEEN = 'not in stock — check the serial';

  // Only a purchase is checked across products; the others need the row's.
  // Resolves to { taken: { SERIAL: true }, owners: { SERIAL: 'Product A' },
  // unseen: { SERIAL: true }, away: { SERIAL: 'Branch' } }: owners, on a
  // sale, are serials of another product, named; unseen, on a sale, ones
  // never in stock under it; away, with branches, ones in stock in another
  // branch than the voucher's.
  // For a phone, also aliases: { IMEI2: IMEI1 } scanned by IMEI 2 (not on a
  // purchase), and invalid: { ENTRY: why } entries a purchase refuses as no
  // IMEI (products#serial_check).
  function serialsTaken(side, productId, lines) {
    var none = { taken: {}, owners: {}, unseen: {}, away: {}, aliases: {}, invalid: {} };
    if (!lines.length || (side !== 'purchase' && !productId)) return Promise.resolve(none);
    return postJSON('/products/serial_check', {
      side: side,
      product_id: productId || '',
      serials: lines.join('\n'),
      voucher_type: val('#voucher_type'),
      voucher_id: val('#purchase_sale_detail_id'),
      branch_id: branchId()
    }).then(function (result) {
      var found = { taken: {}, owners: {}, unseen: {}, away: {}, aliases: {}, invalid: {} };
      (result.taken || []).forEach(function (s) { found.taken[String(s).toUpperCase()] = true; });
      Object.keys(result.owners || {}).forEach(function (s) { found.owners[s.toUpperCase()] = result.owners[s]; });
      (result.unseen || []).forEach(function (s) { found.unseen[String(s).toUpperCase()] = true; });
      Object.keys(result.branches || {}).forEach(function (s) { found.away[s.toUpperCase()] = result.branches[s]; });
      Object.keys(result.aliases || {}).forEach(function (s) { found.aliases[s.toUpperCase()] = result.aliases[s]; });
      Object.keys(result.invalid || {}).forEach(function (s) { found.invalid[s.toUpperCase()] = result.invalid[s]; });
      return found;
    }).catch(function () { return none; });
  }

  // Removed (cocoon hides the row), or inside a hidden section: an
  // amount-only Damage / Settlement hides and disables its lines. Or an
  // invoice line left unticked ("Lines picked from the invoice").
  function lineGone(line) {
    return line.hidden || line.style.display === 'none' || !!line.closest('[hidden]') ||
           line.hasAttribute('data-line-skipped');
  }

  // The quantity the voucher's lines carry for a product.
  function lineQuantityFor(productId) {
    if (!productId) return 0;
    var qty = 0;
    all('[data-line-row]').forEach(function (line) {
      if (lineGone(line)) return;
      var p = line.querySelector('select[name$="[product_id]"]');
      var q = line.querySelector('.quantity-price');
      if (p && q && String(p.value) === String(productId)) qty += num0(q.value);
    });
    return qty;
  }

  function fmtQty(n) { return String(Math.round(n * 100) / 100); }

  function serialEntryBox(row) {
    return row ? row.querySelector('textarea[data-serial-entry]') : null;
  }

  function updateSerialCount(row) {
    var box = serialEntryBox(row);
    var out = row.querySelector('[data-serial-count]');
    if (!box || !out) return;
    var sel = row.querySelector('select[name$="[product_id]"]');
    var have = serialLines(box).length;
    var want = lineQuantityFor(sel && sel.value);
    var over = want > 0 && have > want;
    var imei = rowIsImei(row);
    var noun = imei ? 'IMEI' : 'serial';
    out.textContent = want > 0
      ? have + ' of ' + fmtQty(want) + ' ' + noun + 's entered' + (over ? ' — more than the quantity' : '')
      : have + ' ' + noun + (have === 1 ? '' : 's') + ' entered';
    syncRowKind(row);
    out.classList.toggle('is-over', over);
    out.classList.toggle('is-done', want > 0 && have === want);
    // The save check's note goes once the serials match the units, or once
    // a row no line carries is emptied.
    if (want > 0 ? have === want : have === 0) setSerialNotice(row, '', 'data-serial-shortfall');
  }

  function updateSerialCounts() {
    all('.product-warranty-row').forEach(updateSerialCount);
  }

  function productOnLines(productId) {
    return all('[data-line-row]').some(function (line) {
      if (lineGone(line)) return false;
      var p = line.querySelector('select[name$="[product_id]"]');
      return p && String(p.value) === String(productId);
    });
  }

  // A row addSerialRow opened goes again once no line carries its product and
  // nothing was entered in it. Picking another product on the line, or
  // removing the line, would otherwise leave an empty Serials box that is
  // required on a purchase and stops the save.
  function pruneSerialRows() {
    all('.product-warranty-row[data-auto-serials]').forEach(function (row) {
      if (row.hidden) return;
      var sel = row.querySelector('select[name$="[product_id]"]');
      var box = row.querySelector('textarea');
      if (!sel || (box && serialLines(box).length) || productOnLines(sel.value)) return;
      var rm = row.querySelector('.remove_fields');
      if (rm) rm.click();
    });
  }

  // A row for a product, opened at once; a sale's picker then lists the
  // product's in-stock serials, as on a pick.
  function openSerialRow(productId) {
    addSerialRow(productId, '');
    if (val('#voucher_type') !== 'Sale') return;
    getJSON('/products/get_product_data', { product_id: productId, transaction_type: 'sale', branch_id: branchId() })
      .then(function (result) { addSerialRow(productId, result.warranty_list); })
      .catch(function () { /* the box still takes typed serials */ });
  }

  function warrantyRowsFor(productId) {
    return all('.product-warranty-row').filter(function (r) {
      var s = r.querySelector('select[name$="[product_id]"]');
      return !r.hidden && s && String(s.value) === String(productId);
    });
  }

  // A purchase, a sale, a return or a Damage / Settlement is not saved while a
  // product tracked by serial number (its option carries data-serial) has a
  // serial count other than the units its lines carry. A product with no row
  // -- its row removed -- gets one again, and each row that is off says by
  // how much; the first is brought into view. Serials of any product no line
  // carries (its line removed, or changed to another product) hold the save
  // too: they would move stock with no unit behind them. The server refuses
  // both (VoucherSerials#serials_cover_tracked_products, #serials_on_lines).
  var SERIAL_UNITS = { Purchase: 'bought', Sale: 'sold', SaleReturn: 'returned', PurchaseReturn: 'returned', Settlement: 'settled' };

  function trackedSerialsComplete() {
    var units = SERIAL_UNITS[val('#voucher_type')];
    if (!units) return true;
    var tracked = {};
    all('[data-line-row]').forEach(function (line) {
      if (lineGone(line)) return;
      var sel = line.querySelector('select[name$="[product_id]"]');
      var opt = sel && sel.options[sel.selectedIndex];
      if (opt && opt.value && opt.hasAttribute('data-serial')) tracked[opt.value] = true;
    });

    var first = null;
    // Rows of a tracked product on the lines get their note below.
    all('.product-warranty-row').forEach(function (row) {
      var sel = row.querySelector('select[name$="[product_id]"]');
      var box = row.querySelector('textarea');
      if (row.hidden || !sel || !sel.value) return;
      var onLines = lineQuantityFor(sel.value) > 0;
      if (onLines && tracked[sel.value]) return;
      var stray = !onLines && !!box && serialLines(box).length > 0;
      setSerialNotice(row, stray ? 'No line carries this product — take its serials out or add it to a line.' : '',
                      'data-serial-shortfall');
      if (stray && !first) first = row;
    });
    Object.keys(tracked).forEach(function (id) {
      var want = lineQuantityFor(id);
      if (want <= 0) return;
      if (!warrantyRowsFor(id).length) openSerialRow(id);
      var rows = warrantyRowsFor(id);
      if (!rows.length) return;
      var have = rows.reduce(function (n, r) {
        var box = r.querySelector('textarea');
        return n + (box ? serialLines(box).length : 0);
      }, 0);
      var msg = '';
      if (have < want) msg = 'Enter ' + fmtQty(want - have) + ' more — one serial for each of the ' + fmtQty(want) + ' units ' + units + '.';
      else if (have > want) msg = (have - want) + ' serials more than the ' + fmtQty(want) + ' units ' + units + ' — take them out or raise the quantity.';
      rows.forEach(function (r, i) { setSerialNotice(r, i === 0 ? msg : '', 'data-serial-shortfall'); });
      if (msg && !first) first = rows[0];
    });

    if (!first) return true;
    first.scrollIntoView({ block: 'center' });
    // A return's box is hidden: its first tick takes the focus instead.
    var box = first.querySelector('textarea');
    var target = box && box.hidden ? first.querySelector('input[data-serial-tick]') : box;
    if (target) target.focus();
    return false;
  }

  // attr picks the note: data-serial-notice (what the box holds that cannot
  // be saved, or the generator's complaint) by default,
  // data-serial-shortfall for the save check. Separate, because leaving the
  // box to press Save starts a tidy whose answer would wipe the save's note.
  function setSerialNotice(row, msg, attr) {
    attr = attr || 'data-serial-notice';
    var anchor = row.querySelector('[data-serial-count]') || serialEntryBox(row);
    if (!anchor) return;
    var note = row.querySelector('[' + attr + ']');
    if (msg && !note) {
      note = document.createElement('p');
      note.className = 'crm-field-note crm-field-note--warn';
      note.setAttribute(attr, '');
      note.setAttribute('role', 'alert');
      anchor.insertAdjacentElement('afterend', note);
    }
    if (note) {
      note.textContent = msg;
      note.hidden = !msg;
    }
  }

  // A sale takes one serial per unit: the units its lines sell of the row's
  // product, and the room left in the row's box once that product's other
  // rows are counted. null when the box is not a sale's or no line carries
  // the product (the save check speaks for that row).
  function saleSerialLimit(row, box) {
    if (box.getAttribute('data-serial-entry') !== 'sale') return null;
    var sel = row.querySelector('select[name$="[product_id]"]');
    var units = lineQuantityFor(sel && sel.value);
    if (units <= 0) return null;
    var others = warrantyRowsFor(sel.value).reduce(function (n, r) {
      var b = r === row ? null : r.querySelector('textarea');
      return n + (b ? serialLines(b).length : 0);
    }, 0);
    return { units: units, room: units - others };
  }

  function overSaleUnits(limit) {
    return 'more than the ' + fmtQty(limit.units) + (limit.units === 1 ? ' unit' : ' units') +
           ' sold, raise the quantity first';
  }

  // Sort +lines+ of a row's Serials box: kept, each once in its order, or not
  // to be saved -- entered again, on another row (boxes: serialBoxes()),
  // refused by the server at the box's last check (row.serialRefusals, from
  // tidySerials), or on a sale past the units sold (the later ones go).
  // refused says which and why, '' when nothing.
  function sortSerials(row, box, lines, boxes) {
    var found = row.serialRefusals || { taken: {}, owners: {}, unseen: {}, away: {} };
    var unseenFound = found.unseen || {};
    var awayFound = found.away || {};
    var invalidFound = found.invalid || {};
    var notImei = [];
    var limit = saleSerialLimit(row, box);
    var others = {};
    boxes.forEach(function (b) {
      if (b !== box) serialLines(b).forEach(function (s) { others[s.toUpperCase()] = true; });
    });
    var seen = {}, kept = [], twice = [], elsewhere = [], used = [], unseen = [], ofOther = {}, over = [], atBranch = {};
    lines.forEach(function (s) {
      var key = s.toUpperCase();
      if (seen[key]) { if (twice.indexOf(s) === -1) twice.push(s); return; }
      seen[key] = true;
      if (others[key]) { elsewhere.push(s); return; }
      if (invalidFound[key]) { notImei.push(s); return; }
      if (found.owners[key]) { (ofOther[found.owners[key]] = ofOther[found.owners[key]] || []).push(s); return; }
      if (unseenFound[key]) { unseen.push(s); return; }
      if (awayFound[key]) { (atBranch[awayFound[key]] = atBranch[awayFound[key]] || []).push(s); return; }
      if (found.taken[key]) { used.push(s); return; }
      if (limit && kept.length + 1 > limit.room) { over.push(s); return; }
      kept.push(s);
    });

    var side = box.getAttribute('data-serial-entry');
    var parts = [];
    if (notImei.length) parts.push('not an IMEI (15 digits, valid check digit): ' + notImei.join(', '));
    Object.keys(ofOther).forEach(function (owner) {
      parts.push('of ' + owner + ', not this product: ' + ofOther[owner].join(', '));
    });
    if (unseen.length) parts.push(SERIAL_UNSEEN + ': ' + unseen.join(', '));
    Object.keys(atBranch).forEach(function (branch) {
      parts.push('in stock at ' + branch + ', not this branch — transfer it first: ' + atBranch[branch].join(', '));
    });
    if (used.length) parts.push((SERIAL_REFUSED[side] || 'already taken') + ': ' + used.join(', '));
    if (elsewhere.length) parts.push('already on another row: ' + elsewhere.join(', '));
    if (twice.length) parts.push('entered twice: ' + twice.join(', '));
    if (over.length) parts.push(overSaleUnits(limit) + ': ' + over.join(', '));
    return { kept: kept, refused: parts.join('; ') };
  }

  // What a row's Serials box holds that cannot be saved. '' when nothing.
  function serialProblems(row, box, boxes) {
    return sortSerials(row, box, serialLines(box), boxes).refused;
  }

  // List each row's problems under its box and hold the save on that box
  // until they are corrected. Every row, as a serial on two rows is a problem
  // on both. Runs as the boxes are typed in, so a correction clears the note
  // at once; only a check (tidySerials) asks the server again.
  function flagSerials() {
    var boxes = serialBoxes();
    all('.product-warranty-row').forEach(function (row) {
      var box = serialEntryBox(row);
      if (!box) return;
      var msg = row.hidden ? '' : serialProblems(row, box, boxes);
      setSerialNotice(row, msg ? 'Fix before saving — ' + msg + '.' : '');
      box.setCustomValidity(msg ? 'Correct the serials listed under this box.' : '');
      box.classList.toggle('is-invalid', !!msg);
    });
  }

  // Check a row's box with the server, then take out what cannot be saved
  // (sortSerials) and say under the box what went and why, so a wrong scan
  // does not stay to be found and deleted by hand: the next scan is the only
  // serial. That note goes once a later check of a changed box finds nothing
  // wrong, or the box is emptied by hand (the input listener) — not when a
  // second check (Enter, then leaving the box) finds the box as the first
  // left it (row.serialsAfterTakeOut).
  // A scan rewrites the box, one serial per line.
  // opts.scan === false skips the scan split — for Generate, which legacy
  // never tidied, and for leaving the box. Resolves to what was taken out
  // ('' when nothing), once the box holds what was checked
  // (row.serialsChecked).
  function tidySerials(row, opts) {
    var box = serialEntryBox(row);
    if (!box) return Promise.resolve('');
    window.clearTimeout(row.serialCheckTimer);
    var scan = !opts || opts.scan !== false;
    var side = box.getAttribute('data-serial-entry');
    var sel = row.querySelector('select[name$="[product_id]"]');
    var product = sel && sel.value;
    var want = lineQuantityFor(product);
    var before = box.value;

    var lines = serialLines(box);
    var imei = rowIsImei(row);
    // A scan (Enter), as serail_number_validation took it: where the box's
    // first three characters — the first serial's prefix — turn up again,
    // a new serial starts, so scans that ran together without an Enter
    // between them come apart. Legacy did this on every Enter, when the line
    // carried a quantity. Generate never did. A phone's box splits runs into
    // 15-digit IMEIs instead (splitImeiRuns).
    if (scan && imei) {
      lines = splitImeiRuns(lines);
    } else if (scan && want > 0) {
      var head = box.value.substring(0, 3);
      if (head.length === 3 && !/\s/.test(head)) {
        lines = box.value.split(head).join('\n' + head)
          .split(/\r?\n/).map(function (s) { return s.trim(); }).filter(Boolean);
      }
    }

    return serialsTaken(side, product, lines).then(function (found) {
      // Typed into while the server was asked: check what is there now.
      if (box.value !== before) return tidySerials(row, opts);
      row.serialRefusals = found;
      // A phone scanned by its IMEI 2 is kept as its IMEI 1, the unit's
      // identifier; the box is rewritten below whenever one was swapped.
      var swapped = false;
      lines = lines.map(function (s) {
        var to = (found.aliases || {})[s.toUpperCase()];
        if (to) { swapped = true; return to; }
        return s;
      });
      if (swapped) scan = true;
      var sorted = sortSerials(row, box, lines, serialBoxes());
      if (sorted.refused) {
        lines = sorted.kept;
        setSerialNotice(row, 'Taken out — ' + sorted.refused + '.', 'data-serial-removed');
        row.serialsTakenOut = (row.serialsTakenOut || 0) + 1;
        row.serialsAfterTakeOut = lines.join('\n');
      } else if (row.serialsAfterTakeOut != null && lines.join('\n') !== row.serialsAfterTakeOut) {
        // Changed since the take-out and nothing wrong now: no old error.
        setSerialNotice(row, '', 'data-serial-removed');
        row.serialsAfterTakeOut = null;
      }
      // A trailing newline leaves the cursor on a fresh line for the next
      // scan, as legacy did.
      if (scan || sorted.refused) {
        var tidy = lines.length ? lines.join('\n') + (scan ? '\n' : '') : '';
        if (box.value !== tidy) box.value = tidy;
      }
      row.serialsChecked = box.value;
      updateSerialCount(row);
      matchReturnQuantity(row);
      flagSerials();
      dropTakenFromPickers();
      return sorted.refused;
    });
  }

  // The rows whose Serials box holds what no check has seen: typed and
  // Save pressed before the check leaving the box started had answered, or
  // a box no key, pause or blur has checked. A return's box (hidden) holds
  // only what its ticks offer. Serials a voucher was opened with count as
  // checked (prime): the server lets an edit keep them.
  function uncheckedSerialRows(form) {
    return Array.prototype.slice.call(form.querySelectorAll('.product-warranty-row')).filter(function (row) {
      var box = serialEntryBox(row);
      return !row.hidden && box && !box.hidden && serialLines(box).length > 0 &&
             row.serialsChecked !== box.value;
    });
  }

  function generateSerials(row) {
    var box = serialEntryBox(row);
    var prefix = row.querySelector('[data-gen-prefix]');
    var from = parseInt(row.querySelector('[data-gen-from]').value, 10);
    var to = parseInt(row.querySelector('[data-gen-to]').value, 10);
    if (!box) return;
    if (isNaN(from) || isNaN(to) || to < from) {
      setSerialNotice(row, 'Enter a From and a To number to generate serials, From first.');
      return;
    }
    if (to - from >= 10000) {
      setSerialNotice(row, 'Generate at most 10,000 serials at a time.');
      return;
    }
    var out = [];
    for (var i = from; i <= to; i++) out.push((prefix ? prefix.value.trim() : '') + i);
    box.value = out.join('\n');
    tidySerials(row, { scan: false });
  }

  // --- Return serial ticks ----------------------------------------------------
  // On a sale or purchase return each warranty row lists, one tick each, the
  // serials of its product the return may take back ([data-serial-checks],
  // from <returns>/returnable_serials = SerialStock.returnable): a purchase
  // return those still in stock, so one sold since is never offered; a sale
  // return those still out with the customer. Narrowed to the invoice the
  // return is made from, or else to the party; a sale return lists none until
  // its customer is picked. The ticks are all the row shows: the Serials box
  // is hidden, and a tick writes its serial into it and untick takes it out.
  // A serial the box holds that the list does not offer (one saved on an
  // edited return and sold on since) is listed too, ticked, so it can be
  // taken out. The line's quantity follows the box (matchReturnQuantity), so
  // what is left unticked does not go back. Nothing is ticked on a new
  // return (one made from an invoice opens with its rows empty too), so the
  // user ticks what comes back. Every list has a finder: it narrows the
  // ticks as it is typed, and a serial typed or scanned into it is ticked
  // once it names one exactly (tickFoundSerial) — in whichever row lists it,
  // so a return of several products can be scanned into any one finder —
  // then it empties for the next. Check all / Uncheck all act on every
  // serial the finder matches. A customer can hold thousands of one
  // product's serials, so only the latest SERIAL_TICKS_SHOWN matches are
  // drawn. If the list cannot be fetched, the box is shown to type into
  // instead.
  var SERIAL_TICKS_SHOWN = 300;
  // How long the finder waits after the last key before ticking an exact
  // match: a scanner types a whole serial well inside it, so a serial that
  // begins another is not ticked half way through one. Enter ticks at once.
  var SERIAL_FIND_PAUSE = 350;
  // A scanner types a serial's keys a few ms apart (or it is pasted whole);
  // a hand cannot. Keys that all came closer than this, SERIAL_SCAN_MIN or
  // more of them, are a scan: at the pause it is taken as Enter would take it.
  var SERIAL_SCAN_GAP = 50;
  var SERIAL_SCAN_MIN = 4;

  // The fields return_limits.js reads off [data-return-limit]: the party, the
  // invoice the return is made from, and the return being edited.
  function returnContext() {
    var cfg = one('[data-return-limit]');
    var form = cfg && cfg.closest('form');
    var field = function (name) {
      var el = name && form && form.querySelector('[name="' + name + '"]');
      return el ? el.value : '';
    };
    return {
      party: field(cfg && cfg.getAttribute('data-party-field')),
      source: field(cfg && cfg.getAttribute('data-source-field')),
      voucher: (cfg && cfg.getAttribute('data-voucher-id')) || ''
    };
  }

  // The invoice a Damage / Settlement is made against is picked on its form
  // ("Against invoice"); on a return it is fixed. Its serials are narrowed to
  // that invoice, so changing it lists them again.
  function isReturnSource(el) {
    var cfg = one('[data-return-limit]');
    var name = cfg && cfg.getAttribute('data-source-field');
    return !!name && !!el.getAttribute && el.getAttribute('name') === name;
  }

  function serialTicks(checks) {
    return Array.prototype.slice.call(checks.querySelectorAll('input[data-serial-tick]'));
  }

  // Ask for the row's list again: its product, or the party, changed.
  function loadSerialChecks(row) {
    var checks = row.querySelector('[data-serial-checks]');
    if (!checks) return;
    var sel = row.querySelector('select[name$="[product_id]"]');
    var token = String(Math.random());
    checks.dataset.loading = token;
    if (!sel || !sel.value) { renderSerialChecks(row, [], ''); return; }
    var ctx = returnContext();
    getJSON(checks.getAttribute('data-url'), {
      product_id: sel.value, sys_user_id: ctx.party, source_id: ctx.source, voucher_id: ctx.voucher,
      branch_id: branchId()
    }).then(function (result) {
      if (checks.dataset.loading !== token) return;
      if (result.serials === null) {
        renderSerialChecks(row, [], 'Pick the customer to list the serials sold to them.');
      } else {
        var serials = result.serials || [];
        // A phone's other numbers, by its IMEI 1: the finder matches any.
        row.returnableNumbers = {};
        Object.keys(result.numbers || {}).forEach(function (s) {
          var fields = result.numbers[s] || {};
          var up = {};
          Object.keys(fields).forEach(function (k) { if (fields[k]) up[k] = String(fields[k]).toUpperCase(); });
          row.returnableNumbers[s.toUpperCase()] = up;
        });
        renderSerialChecks(row, serials, serials.length ? '' : 'No serials of this product left to return.');
      }
    }).catch(function () {
      if (checks.dataset.loading !== token) return;
      showSerialBox(row);
      renderSerialChecks(row, [], 'The serials could not be listed; type them in the box below.');
    });
  }

  // The fallback: the hidden box and its count, to type serials into —
  // required again, as on the other vouchers (syncSerialRequired).
  function showSerialBox(row) {
    var box = serialEntryBox(row);
    var count = row.querySelector('[data-serial-count]');
    if (box) {
      box.hidden = false;
      box.setAttribute('data-serial-required', '');
      syncSerialRequired();
    }
    if (count) count.hidden = false;
  }

  function renderSerialChecks(row, serials, note) {
    var checks = row.querySelector('[data-serial-checks]');
    // What the box holds that the list does not offer goes on the end, so
    // the ticks still show — and can take out — everything that is saved.
    var box = serialEntryBox(row);
    var offered = {};
    serials.forEach(function (s) { offered[s.toUpperCase()] = true; });
    var extra = box ? serialLines(box).filter(function (s) {
      var key = s.toUpperCase();
      if (offered[key]) return false;
      offered[key] = true;
      return true;
    }) : [];
    row.returnableSerials = serials.concat(extra);
    serials = row.returnableSerials;
    checks.dataset.note = serials.length ? '' : (note || '');
    checks.dataset.found = '';
    var finder = checks.querySelector('[data-serial-checks-filter]');
    finder.hidden = !serials.length;
    if (finder.hidden) emptySerialFinder(finder);
    drawSerialChecks(row);
  }

  function serialFinder(row) {
    return row.querySelector('[data-serial-checks-filter]');
  }

  // A listed phone's other numbers (IMEI 2, serial, EID), upcased; [] for a
  // serial that has none.
  function phoneNumbersOf(row, serial) {
    var fields = (row.returnableNumbers || {})[serial.toUpperCase()] || {};
    return UNIT_FIELDS.map(function (f) { return fields[f.key]; }).filter(Boolean);
  }

  // A tick's text: a phone shows its IMEI 2 and serial beside its IMEI 1
  // (the EID is matched, but too long to print on every tick).
  function phoneTickLabel(row, serial) {
    var fields = (row.returnableNumbers || {})[serial.toUpperCase()] || {};
    var text = serial;
    if (fields.imei_2) text += ' · ' + fields.imei_2;
    if (fields.device_serial) text += ' · S/N ' + fields.device_serial;
    return text;
  }

  // Every serial of the row's list the finder matches, drawn or not.
  function matchingSerials(row) {
    var finder = serialFinder(row);
    var find = finder ? finder.value.trim().toUpperCase() : '';
    return (row.returnableSerials || []).filter(function (s) {
      if (!find) return true;
      return [s.toUpperCase()].concat(phoneNumbersOf(row, s)).some(function (n) { return n.indexOf(find) !== -1; });
    });
  }

  // The ticks the finder matches, the latest SERIAL_TICKS_SHOWN of them.
  function drawSerialChecks(row) {
    var checks = row.querySelector('[data-serial-checks]');
    var list = checks.querySelector('[data-serial-checks-list]');
    var matches = matchingSerials(row);
    var shown = matches.slice(-SERIAL_TICKS_SHOWN);
    checks.dataset.more = matches.length > shown.length
      ? 'showing the latest ' + shown.length + ' of ' + matches.length + ' — find others above' : '';
    list.textContent = '';
    shown.forEach(function (serial) {
      var label = document.createElement('label');
      label.className = 'crm-serial-check';
      var tick = document.createElement('input');
      tick.type = 'checkbox';
      tick.value = serial;
      tick.setAttribute('data-serial-tick', '');
      label.appendChild(tick);
      label.appendChild(document.createTextNode(phoneTickLabel(row, serial)));
      list.appendChild(label);
    });
    syncSerialTicks(row);
  }

  // Tick what the box holds, and say how many of the list are ticked.
  function syncSerialTicks(row) {
    var checks = row && row.querySelector('[data-serial-checks]');
    if (!checks) return;
    var box = serialEntryBox(row);
    var entered = {};
    if (box) serialLines(box).forEach(function (s) { entered[s.toUpperCase()] = true; });
    var ticks = serialTicks(checks);
    var shownTicked = 0;
    ticks.forEach(function (tick) {
      tick.checked = !!entered[tick.value.toUpperCase()];
      if (tick.checked) shownTicked++;
    });
    var listed = row.returnableSerials || [];
    var ticked = listed.filter(function (s) { return entered[s.toUpperCase()]; }).length;
    var note = checks.querySelector('[data-serial-checks-note]');
    note.textContent = checks.dataset.note ||
      (listed.length ? (checks.dataset.found ? checks.dataset.found + ' · ' : '') +
                       ticked + ' of ' + listed.length + ' ticked to return' +
                       (checks.dataset.more ? ' · ' + checks.dataset.more : '') : '');
    // A scan that is in no list is said in red.
    note.classList.toggle('is-missing', !checks.dataset.note && !!checks.dataset.found && checks.dataset.missing === '1');
    // Check all / Uncheck all: shown with any list, idle when there is
    // nothing for them to do. Narrowed by the finder, they say so.
    var matches = matchingSerials(row);
    var matchedTicked = matches.filter(function (s) { return entered[s.toUpperCase()]; }).length;
    var narrowed = !!serialFinder(row).value.trim();
    var checkAll = checks.querySelector('[data-serial-checks-all]');
    var uncheckAll = checks.querySelector('[data-serial-checks-none]');
    checkAll.hidden = uncheckAll.hidden = !listed.length;
    checkAll.disabled = !matches.length || matchedTicked === matches.length;
    uncheckAll.disabled = !matchedTicked;
    checkAll.textContent = narrowed ? 'Check matches' : 'Check all';
    uncheckAll.textContent = narrowed ? 'Uncheck matches' : 'Uncheck all';
    // The save's "nothing ticked" note goes with the first tick.
    if (box && serialLines(box).length) setSerialNotice(row, '', 'data-serial-empty');
  }

  // Tick (on) or untick +serials+ of the row: written into, or taken out of,
  // the box the ticks mirror, whether drawn or not.
  function setSerialsTicked(row, serials, on) {
    var box = serialEntryBox(row);
    if (!box) return;
    var keys = {};
    serials.forEach(function (s) { keys[s.toUpperCase()] = true; });
    var lines = serialLines(box);
    if (on) {
      var held = {};
      lines.forEach(function (s) { held[s.toUpperCase()] = true; });
      lines = lines.concat(serials.filter(function (s) { return !held[s.toUpperCase()]; }));
    } else {
      lines = lines.filter(function (s) { return !keys[s.toUpperCase()]; });
    }
    box.value = lines.join('\n');
    box.dispatchEvent(new Event('input', { bubbles: true }));
  }

  // Every serial the return's lists hold that +test+ (given it upper-cased)
  // accepts, as { row, serial }: the finder's own row first (+row+ may be
  // null), then the others -- with those put away with an unticked invoice
  // line, whose serial ticks the line back (pickLinesOf).
  function listedSerials(row, test) {
    var rows = (row ? [row] : []).concat(all('.product-warranty-row').filter(function (r) {
      return r !== row && (!r.hidden || r.hasAttribute('data-line-skipped')) &&
             r.querySelector('[data-serial-checks]');
    }));
    var found = [];
    rows.forEach(function (r) {
      (r.returnableSerials || []).forEach(function (s) {
        // A phone matched by its IMEI 2, serial or EID is still ticked by
        // its IMEI 1.
        if (test(s.toUpperCase()) || phoneNumbersOf(r, s).some(test)) found.push({ row: r, serial: s });
      });
    });
    return found;
  }

  function serialTicked(row, serial) {
    var box = serialEntryBox(row);
    var key = serial.toUpperCase();
    return !!box && serialLines(box).some(function (s) { return s.toUpperCase() === key; });
  }

  function emptySerialFinder(finder) {
    finder.value = '';
    finder.lastKeyAt = 0;
    finder.byHand = false;
  }

  // The finder names a listed serial: tick it, say so, and empty the finder
  // for the next scan (the focus stays in it). It is looked for in every row
  // — its own first — so a serial scanned into another product's finder is
  // ticked where it is listed. +whole+ (Enter, or a scan's pause) takes the
  // finder as all there is: one serial alone containing it is ticked too (a
  // serial saved as "S/N: 123" for a label reading 123), and one in no list
  // is said so and emptied. Typed by hand, one that begins another listed
  // serial waits for Enter or more keys, and one not listed waits.
  function tickFoundSerial(finder, whole) {
    var row = finder.closest('.product-warranty-row');
    var checks = row && row.querySelector('[data-serial-checks]');
    var want = finder.value.trim();
    if (!checks || !want) return;
    var key = want.toUpperCase();
    var hits = listedSerials(row, function (s) { return s === key; });
    var several = 0;
    if (!hits.length && whole && key.length >= SERIAL_SCAN_MIN) {
      var inside = listedSerials(row, function (s) { return s.indexOf(key) !== -1; });
      var distinct = {};
      inside.forEach(function (h) { distinct[h.serial.toUpperCase()] = true; });
      several = Object.keys(distinct).length;
      if (several === 1) hits = inside;
    }

    if (!hits.length) {
      if (!whole) return;
      // Part of several: left in the finder, narrowed, to pick from.
      if (several > 1) {
        checks.dataset.found = want + ' matches ' + several + ' serials';
        checks.dataset.missing = '';
        syncSerialTicks(row);
        return;
      }
      checks.dataset.found = want + ' is not in the list';
      checks.dataset.missing = '1';
      emptySerialFinder(finder);
      drawSerialChecks(row);
      return;
    }
    if (!whole && listedSerials(row, function (s) { return s.length > key.length && s.indexOf(key) === 0; }).length) {
      checks.dataset.found = 'Enter ticks ' + hits[0].serial;
      checks.dataset.missing = '';
      syncSerialTicks(row);
      return;
    }

    // The same serial on two rows: the one not ticked yet.
    var hit = hits.filter(function (h) { return !serialTicked(h.row, h.serial); })[0] || hits[0];
    var already = serialTicked(hit.row, hit.serial);
    var said = hit.serial + (already ? ' was ticked already' : ' ticked');
    if (hit.row !== row) {
      var sel = hit.row.querySelector('select[name$="[product_id]"]');
      var product = sel && sel.selectedIndex >= 0 ? sel.options[sel.selectedIndex].text.trim() : '';
      var there = hit.row.querySelector('[data-serial-checks]');
      there.dataset.found = said;
      there.dataset.missing = '';
      if (product) said += ' under ' + product;
    }
    checks.dataset.found = said;
    checks.dataset.missing = '';
    emptySerialFinder(finder);
    if (hit.row.hasAttribute('data-line-skipped')) pickLinesOf(hit.row);
    if (!already) setSerialsTicked(hit.row, [hit.serial], true);
    drawSerialChecks(row);
    if (hit.row !== row) drawSerialChecks(hit.row);
  }

  // A return's rows hold no `required` box (it is hidden), so the save is
  // refused here for a row with nothing ticked, as the box once refused it
  // blank; and for one whose box is flagged (setSerialNotice), which the
  // browser cannot point at. The first is brought into view.
  function returnSerialsTicked() {
    var first = null;
    all('.product-warranty-row').forEach(function (row) {
      if (row.hidden || !row.querySelector('[data-serial-checks]')) return;
      var box = serialEntryBox(row);
      if (!box || !box.hidden) return;
      var empty = !serialLines(box).length;
      setSerialNotice(row, empty ? 'Tick the serials to return, or remove this row.' : '', 'data-serial-empty');
      if ((empty || !box.validity.valid) && !first) first = row;
    });
    if (!first) return true;
    first.scrollIntoView({ block: 'center' });
    var tick = first.querySelector('input[data-serial-tick]');
    if (tick) tick.focus();
    return false;
  }

  // Write the ticks drawn into the box: what it holds that they do not offer
  // first, as it was (a listed serial the finder hides among it), then the
  // ticked serials in the list's order.
  function applySerialTicks(row) {
    var box = serialEntryBox(row);
    var checks = row.querySelector('[data-serial-checks]');
    if (!box || !checks) return;
    var listed = {}, ticked = [];
    serialTicks(checks).forEach(function (tick) {
      listed[tick.value.toUpperCase()] = true;
      if (tick.checked) ticked.push(tick.value);
    });
    var kept = serialLines(box).filter(function (s) { return !listed[s.toUpperCase()]; });
    box.value = kept.concat(ticked).join('\n');
    // Counts, flags, the ticks' own note and the line's quantity, as typing
    // would.
    box.dispatchEvent(new Event('input', { bubbles: true }));
  }

  // On a return, the line's quantity follows the box — ticked, typed or
  // scanned: the units of a product tracked by serial number (its option
  // carries data-serial) are the serials entered for it, one each, as the
  // save requires (trackedSerialsComplete). Only when one line carries the
  // product — with several, which gave up a unit is anyone's guess, and the
  // count under the box says what is off.
  function matchReturnQuantity(row) {
    if (!row || !row.querySelector('[data-serial-checks]')) return;
    var sel = row.querySelector('select[name$="[product_id]"]');
    if (!sel || !sel.value) return;
    var lines = all('[data-line-row]').filter(function (line) {
      if (lineGone(line)) return false;
      var p = line.querySelector('select[name$="[product_id]"]');
      return p && String(p.value) === String(sel.value);
    });
    var lineSel = lines.length === 1 && lines[0].querySelector('select[name$="[product_id]"]');
    var opt = lineSel && lineSel.options[lineSel.selectedIndex];
    if (!opt || !opt.hasAttribute('data-serial')) return;
    var qty = lines[0].querySelector('.quantity-price');
    if (!qty) return;
    var units = warrantyRowsFor(sel.value).reduce(function (n, r) {
      var box = serialEntryBox(r);
      return n + (box ? serialLines(box).length : 0);
    }, 0);
    if (num0(qty.value) === units) return;
    qty.value = units;
    // input: the limit, price and serial-count checks; change: the line's
    // own onchange (costUpdateReturn), which totals the bill.
    qty.dispatchEvent(new Event('input', { bubbles: true }));
    qty.dispatchEvent(new Event('change', { bubbles: true }));
  }

  // --- Lines picked from the invoice ------------------------------------------
  // A return or a Damage made from an invoice of several lines opens with
  // every line of it, each holding what is left to take back, under a bar
  // ([data-line-pick], ReturnLimitLookup#pick_return_lines) -- and a Return
  // tick on each line, none ticked: the user ticks the lines coming back, so
  // returning 10 of a sale's 20 products is 10 ticks, not 10 removals. An
  // unticked line stays in view, greyed, its fields disabled (not posted, not
  // checked by the browser), and out of the totals (rowHidden), the serial
  // counts (lineGone) and the limits (return_limits.js, told by a
  // 'line-pick:change' event). Its product's serial row is put away with it
  // and comes back, as it was, with the tick. Tick all / Untick all act on
  // every line. The bar's finder takes a product code or name, or a serial
  // of one of the lines' products, typed or scanned, at Enter or at a scan's
  // pause as the serial finder does: it ticks that line (and the serial),
  // then empties for the next. Lines added by hand are not the invoice's and
  // carry no tick. Save is refused while no line is on the return.
  function linePickBar() { return one('[data-line-pick]'); }

  // The invoice's lines still on the form (an unsaved line removed is gone).
  function pickLines() { return all('[data-line-row][data-line-pick-row]'); }

  // What a line or a serial row posts: everything but the ticks and finders,
  // which have no name.
  function postedFields(row) {
    return Array.prototype.slice.call(row.querySelectorAll('input[name], select[name], textarea[name]'));
  }

  function setLinePicked(line, on) {
    var tick = line.querySelector('input[data-line-pick-tick]');
    if (tick) tick.checked = on;
    line.toggleAttribute('data-line-skipped', !on);
    postedFields(line).forEach(function (el) { el.disabled = !on; });
  }

  // A line's product or item as its picker labels it, "title ⟶ code".
  function lineProduct(line) {
    var sel = line.querySelector('select[name$="[product_id]"], select[name$="[item_id]"]');
    var opt = sel && sel.selectedIndex >= 0 ? sel.options[sel.selectedIndex] : null;
    var parts = (opt && opt.value ? opt.text : '').split('⟶');
    return { title: parts[0].trim(), code: (parts[1] || '').trim() };
  }

  // Tick the invoice lines of +serialRow+'s product.
  function pickLinesOf(serialRow) {
    var sel = serialRow.querySelector('select[name$="[product_id]"]');
    if (!sel || !sel.value) return;
    pickLines().forEach(function (line) {
      var p = line.querySelector('select[name$="[product_id]"]');
      if (p && String(p.value) === String(sel.value)) setLinePicked(line, true);
    });
    syncLinePick();
  }

  // A serial row of an invoice line's product shows while a line on the
  // return carries the product, and is put away -- hidden, its fields
  // disabled -- while none does. What was ticked in it stays.
  function syncPickSerialRows() {
    all('.product-warranty-row[data-line-pick-serials]').forEach(function (row) {
      var sel = row.querySelector('select[name$="[product_id]"]');
      var off = !!sel && !!sel.value && !productOnLines(sel.value);
      if (off === row.hasAttribute('data-line-skipped')) return;
      row.hidden = off;
      row.toggleAttribute('data-line-skipped', off);
      postedFields(row).forEach(function (el) { el.disabled = off; });
    });
  }

  // The bar's note, buttons, the serial rows and the totals, after any tick.
  function syncLinePick() {
    var bar = linePickBar();
    if (!bar) return;
    var lines = pickLines();
    var ticked = lines.filter(function (l) { return !l.hasAttribute('data-line-skipped'); }).length;
    var note = bar.querySelector('[data-line-pick-note]');
    var of = lines.length + (lines.length === 1 ? ' line' : ' lines') + ' of ' + bar.dataset.invoice;
    note.textContent = (bar.dataset.found ? bar.dataset.found + ' · ' : '') +
      (ticked ? ticked + ' of ' + of + ' ticked'
              : 'Tick the lines ' + bar.dataset.action + ' — none of the ' + of + ' ticked yet');
    note.classList.toggle('is-missing', !!bar.dataset.found && bar.dataset.missing === '1');
    bar.querySelector('[data-line-pick-all]').disabled = ticked === lines.length;
    bar.querySelector('[data-line-pick-none]').disabled = !ticked;
    syncPickSerialRows();
    costUpdateReturn();
    updateSerialCounts();
    document.dispatchEvent(new CustomEvent('line-pick:change'));
  }

  function pickSaid(bar, said, missing) {
    bar.dataset.found = said;
    bar.dataset.missing = missing ? '1' : '';
  }

  // The finder names a line's product (its code or name, exactly), or a
  // serial one of the lines' serial rows lists: tick it. +whole+ (Enter, or
  // a scan's pause) takes the finder as all there is: a line whose code or
  // name contains it is ticked too when it is the only one, several are
  // said, and nothing found is said in red; the finder empties but for
  // several. Typed by hand, a code that begins another line's waits.
  function pickFound(finder, whole) {
    var bar = linePickBar();
    var want = finder.value.trim();
    if (!bar || !want) return;
    var key = want.toUpperCase();
    var lines = pickLines();
    var named = function (test) {
      return lines.filter(function (l) {
        var p = lineProduct(l);
        return (p.code && test(p.code.toUpperCase())) || (p.title && test(p.title.toUpperCase()));
      });
    };
    var hits = named(function (s) { return s === key; });
    if (hits.length && !whole && named(function (s) { return s.length > key.length && s.indexOf(key) === 0; }).length) {
      pickSaid(bar, 'Enter ticks ' + lineProduct(hits[0]).title, false);
      syncLinePick();
      return;
    }
    if (!hits.length && whole) hits = named(function (s) { return s.indexOf(key) !== -1; });

    if (hits.length === 1) {
      var line = hits[0];
      var already = !line.hasAttribute('data-line-skipped');
      setLinePicked(line, true);
      pickSaid(bar, lineProduct(line).title + (already ? ' was ticked already' : ' ticked'), false);
      emptySerialFinder(finder);
      syncLinePick();
      line.scrollIntoView({ block: 'nearest' });
      return;
    }
    if (hits.length > 1) {
      if (!whole) return;
      pickSaid(bar, want + ' matches ' + hits.length + ' lines: ' +
               hits.map(function (l) { return lineProduct(l).title; }).join(', '), false);
      syncLinePick();
      return;
    }

    var serials = listedSerials(null, function (s) { return s === key; });
    if (serials.length) {
      var hit = serials.filter(function (h) { return !serialTicked(h.row, h.serial); })[0] || serials[0];
      var ticked = serialTicked(hit.row, hit.serial);
      var sel = hit.row.querySelector('select[name$="[product_id]"]');
      var product = sel && sel.selectedIndex >= 0 ? sel.options[sel.selectedIndex].text.split('⟶')[0].trim() : '';
      pickSaid(bar, hit.serial + (ticked ? ' was ticked already' : ' ticked') + (product ? ' under ' + product : ''), false);
      emptySerialFinder(finder);
      pickLinesOf(hit.row);
      if (!ticked) setSerialsTicked(hit.row, [hit.serial], true);
      return;
    }

    if (!whole) return;
    pickSaid(bar, want + ' is not on ' + bar.dataset.invoice, true);
    emptySerialFinder(finder);
    syncLinePick();
  }

  // --- The finder's list ------------------------------------------------------
  // Clicked or focused, the finder opens a list of the invoice's lines still
  // on the form -- each one's product, code and what is left to take back
  // (the "max" return_limits.js puts on its Qty label), the ticked ones
  // marked -- narrowed to the lines whose code or name holds what is typed.
  // Clicking one, or Enter on one reached with the arrows, ticks it, or
  // unticks it when it was ticked; Escape or leaving the finder closes it.
  // A scan still ticks at its pause, as before (pickFound).
  function pickMenu(finder) {
    var wrap = finder && finder.closest('.crm-line-pick-find-wrap');
    return wrap && wrap.querySelector('[data-line-pick-menu]');
  }

  function pickMenuOpen(menu) { return !!menu && !menu.hidden; }

  // The invoice's lines a user can still tick (not removed from the form).
  function pickableLines() {
    return pickLines().filter(function (line) {
      var row = line.closest('.nested-fields') || line;
      return !line.hidden && !isHidden(line) && !isHidden(row) && !row.closest('[hidden]');
    });
  }

  function lineMax(line) {
    var max = line.querySelector('[data-return-max]');
    var text = max ? max.textContent.replace(/^[\s·]+/, '').trim() : '';
    if (text) return text;
    var qty = line.querySelector('input[name$="[quantity]"]');
    return qty && qty.value ? 'qty ' + qty.value : '';
  }

  function renderPickMenu(finder) {
    var menu = pickMenu(finder);
    if (!menu) return;
    var list = menu.querySelector('[data-line-pick-list]');
    var key = finder.value.trim().toUpperCase();
    var lines = pickableLines().filter(function (line) {
      if (!key) return true;
      var p = lineProduct(line);
      return p.code.toUpperCase().indexOf(key) !== -1 || p.title.toUpperCase().indexOf(key) !== -1;
    });
    list.innerHTML = '';
    if (!lines.length) {
      var none = document.createElement('li');
      none.className = 'crm-cs-none';
      none.textContent = key ? 'No line of ' + linePickBar().dataset.invoice + ' matches — Enter looks for a serial'
                             : 'No line left on ' + linePickBar().dataset.invoice;
      list.appendChild(none);
    }
    lines.forEach(function (line, i) {
      var p = lineProduct(line);
      var ticked = !line.hasAttribute('data-line-skipped');
      var opt = document.createElement('li');
      opt.className = 'crm-cs-opt has-hint' + (ticked ? ' is-selected' : '');
      opt.id = 'line_pick_opt_' + i;
      opt.setAttribute('role', 'option');
      opt.setAttribute('aria-selected', ticked ? 'true' : 'false');
      opt.lineRow = line;
      var label = document.createElement('span');
      label.className = 'crm-cs-opt-label';
      label.textContent = (ticked ? '✓ ' : '') + (p.title || 'Line ' + (i + 1)) + (p.code ? ' ⟶ ' + p.code : '');
      var hint = document.createElement('span');
      hint.className = 'crm-cs-hint';
      hint.textContent = [lineMax(line), ticked ? 'ticked' : ''].filter(Boolean).join(' · ');
      opt.appendChild(label);
      opt.appendChild(hint);
      list.appendChild(opt);
    });
    menu.hidden = false;
    finder.setAttribute('aria-expanded', 'true');
    finder.removeAttribute('aria-activedescendant');
  }

  function closePickMenu(finder) {
    var menu = pickMenu(finder);
    if (!menu || menu.hidden) return;
    menu.hidden = true;
    finder.setAttribute('aria-expanded', 'false');
    finder.removeAttribute('aria-activedescendant');
  }

  // Arrow keys: move the active option (+step+ 1 or -1), kept in view.
  function movePickMenu(finder, step) {
    var menu = pickMenu(finder);
    if (!pickMenuOpen(menu)) renderPickMenu(finder);
    var opts = Array.prototype.slice.call(menu.querySelectorAll('.crm-cs-opt'));
    if (!opts.length) return;
    var at = opts.findIndex(function (o) { return o.classList.contains('is-active'); });
    if (at !== -1) opts[at].classList.remove('is-active');
    at = at === -1 ? (step > 0 ? 0 : opts.length - 1) : (at + step + opts.length) % opts.length;
    opts[at].classList.add('is-active');
    opts[at].scrollIntoView({ block: 'nearest' });
    finder.setAttribute('aria-activedescendant', opts[at].id);
  }

  function activePickOpt(finder) {
    var menu = pickMenu(finder);
    return pickMenuOpen(menu) ? menu.querySelector('.crm-cs-opt.is-active') : null;
  }

  // Tick the option's line, or untick it when it was ticked.
  function pickFromMenu(finder, opt) {
    var line = opt && opt.lineRow;
    var bar = linePickBar();
    if (!line || !bar) return;
    var on = line.hasAttribute('data-line-skipped');
    setLinePicked(line, on);
    pickSaid(bar, lineProduct(line).title + (on ? ' ticked' : ' unticked'), false);
    window.clearTimeout(finder.findTimer);
    emptySerialFinder(finder);
    syncLinePick();
    closePickMenu(finder);
    line.scrollIntoView({ block: 'nearest' });
  }

  // Save: a line on the return, and every unticked line's fields disabled
  // again first -- a Damage's Type switch re-enables all its line fields.
  function linesPicked() {
    var bar = linePickBar();
    if (!bar || bar.closest('[hidden]')) return true;
    pickLines().forEach(function (line) {
      if (line.hasAttribute('data-line-skipped')) setLinePicked(line, false);
    });
    syncPickSerialRows();
    var onReturn = all('[data-line-row]').some(function (line) {
      var sel = line.querySelector('select.product');
      return !lineGone(line) && !!sel && !!sel.value;
    });
    if (onReturn) return true;
    pickSaid(bar, 'Tick at least one line to save', true);
    syncLinePick();
    bar.scrollIntoView({ block: 'center' });
    var finder = bar.querySelector('[data-line-pick-find]');
    if (finder) finder.focus();
    return false;
  }

  function addLineTick(line, bar) {
    var label = document.createElement('label');
    label.className = 'crm-line-pick';
    var head = document.createElement('span');
    head.className = 'crm-line-label';
    head.textContent = bar.dataset.tick || 'Return';
    var tick = document.createElement('input');
    tick.type = 'checkbox';
    tick.setAttribute('data-line-pick-tick', '');
    tick.setAttribute('aria-label', head.textContent + ' ' + (lineProduct(line).title || 'this line'));
    label.appendChild(head);
    label.appendChild(tick);
    line.insertBefore(label, line.firstChild);
    line.setAttribute('data-line-pick-row', '');
  }

  // Ticks on the lines the page opened with, none ticked, and their
  // products' serial rows marked to follow them.
  function initLinePick() {
    var bar = linePickBar();
    if (!bar || bar.dataset.linePickReady) return;
    bar.dataset.linePickReady = '1';
    var section = bar.closest('.crm-form-section') || document;
    var products = {};
    Array.prototype.forEach.call(section.querySelectorAll('[data-line-row]'), function (line) {
      addLineTick(line, bar);
      setLinePicked(line, false);
      var p = line.querySelector('select[name$="[product_id]"]');
      if (p && p.value) products[p.value] = true;
    });
    all('.product-warranty-row').forEach(function (row) {
      var sel = row.querySelector('select[name$="[product_id]"]');
      if (sel && products[sel.value]) row.setAttribute('data-line-pick-serials', '');
    });
    syncLinePick();
  }

  // After a pick auto-adds the next line, put the cursor in that line's product
  // picker, as the legacy form did (chosen:activate on the new row) — so the
  // next product is typed straight away instead of clicked for.
  //
  // Only when focus is still on the picker just used. A barcode scan keeps it
  // in the scan box, and someone who already tabbed on to Qty keeps it there.
  function focusNextLine(pickedId) {
    var picked = byId(pickedId);
    var active = document.activeElement;
    if (picked && active && active !== document.body) {
      var wrap = picked.closest('.crm-cs') || picked;
      if (active !== picked && !wrap.contains(active)) return;
    }
    var selects = all('select.product').filter(function (s) {
      var r = s.closest('.nested-fields');
      return !(r && r.hidden) && !s.value;
    });
    var next = selects[selects.length - 1];
    if (!next) return;
    var cs = next.closest('.crm-cs');
    var target = (cs && cs.querySelector('.crm-cs-field')) || next;
    // .is-active shows the focus ring: :focus-visible does not match focus a
    // script sets after a mouse click, so the picker looked inactive.
    target.classList.add('is-active');
    target.addEventListener('blur', function off() {
      target.classList.remove('is-active');
      target.removeEventListener('blur', off);
    });
    target.focus();
  }

  // A product (or raw item) goes on one line of a purchase or sale (and their
  // returns); more of it is that line's quantity. Picking one already on another live line of the same
  // kind (a Sale_type and a Return_type line may share it) puts this picker
  // back to what it held, says which line has it, and puts the cursor in that
  // line's quantity. The voucher refuses the same on save
  // (VoucherSingleLinePerProduct). Returns true when the pick was refused.
  //
  // The picker's own previous value is kept in data-line-pick: by the time
  // onchange runs, the select already holds the new one.
  function lineAlreadyHas(select) {
    if (!select || !select.value) return false;
    var field = /_item_id$/.test(select.id) ? 'item_id' : 'product_id';
    var typeOf = function (sel) {
      var row = sel.closest('.nested-fields, [data-line-row], tr');
      var type = row && row.querySelector('[name$="[purchase_sale_type]"]');
      return type ? type.value : '';
    };
    // An unticked invoice line still holds its product: picked on another
    // line, it is ticked instead. An invoice line holds its product whatever
    // the type of a line added by hand (which opens as Sale_type).
    var lines = all('select[id^="purchase_sale_detail_purchase_sale_items_attributes_"][id$="_' + field + '"]')
      .filter(function (s) { return !rowHidden(s, 3) || !!s.closest('[data-line-skipped]'); });
    var other = lines.filter(function (s) {
      return s !== select && s.value === select.value &&
             (typeOf(s) === typeOf(select) || !!s.closest('[data-line-pick-row]'));
    })[0];

    if (!other) {
      select.dataset.linePick = select.value;
      return false;
    }

    var picked = select.options[select.selectedIndex];
    var title = picked ? picked.textContent.split('→')[0].trim() : 'This product';
    var previous = select.dataset.linePick;
    if (previous === undefined) {
      var saved = Array.prototype.filter.call(select.options, function (o) { return o.defaultSelected; })[0];
      previous = saved ? saved.value : '';
    }
    // No change event: that would run this picker's onchange (set_cost) again.
    // The picker repaints itself after onchange returns (crm_scaffold choose).
    select.value = previous;

    var row = other.closest('.nested-fields, [data-line-row], tr');
    var skipped = row && row.hasAttribute('data-line-skipped');
    if (skipped) {
      setLinePicked(row, true);
      syncLinePick();
    }
    var message = title + (skipped ? ' is on line ' + (lines.indexOf(other) + 1) + ' of the invoice — ticked it there;' +
                                     ' change the quantity there.'
                                   : ' is already on line ' + (lines.indexOf(other) + 1) + ' — change the quantity there.');
    if (window.crmToast) window.crmToast(message, skipped ? 'ok' : 'bad'); else window.alert(message);

    var qty = row && row.querySelector('.quantity-price');
    if (qty) { qty.focus(); qty.select(); }
    return true;
  }

  function set_cost(value, id) {
    var prefix = rowPrefix(id, '_product_id');
    if (!prefix) return;
    if (lineAlreadyHas(byId(id))) return;
    getJSON('/products/get_product_data', { product_id: value, transaction_type: 'purchase', branch_id: branchId() })
      .then(function (result) {
        fillRow(prefix, result);
        costUpdate();
        // A product tracked by serial number opens its warranty row on every
        // pick. It used to only when the line picked on was the last one, so
        // changing the product of an earlier line opened none.
        if (result.serial) addSerialRow(value, result.warranty_list);
        updateSerialCounts();
        // Auto-add the next line once this one is filled, as before.
        var qtys = all('.quantity-price');
        var last = qtys[qtys.length - 1];
        if (last && last.valueAsNumber === 1) {
          var addProduct = one('a.add_fields.new_product');
          if (addProduct) addProduct.click();
          focusNextLine(id);
        }
      })
      .catch(function () { window.alert('something wrong!'); });
  }

  function set_raw_cost(value, id) {
    var prefix = rowPrefix(id, '_item_id');
    if (!prefix) return;
    if (lineAlreadyHas(byId(id))) return;
    getJSON('/items/get_item_data', { item_id: value, branch_id: branchId() })
      .then(function (result) { fillRow(prefix, result); costUpdate(); })
      .catch(function () { window.alert('something wrong!'); });
  }

  // --- Sale invoice (pos/purchase_sale_details#new) ------------------------
  // set_sale is set_cost's sale-side twin: same endpoint, but it also carries
  // the order/purchase/sale ids, writes the GST columns, and refuses a product
  // that has no stock left.
  //
  // The stock and cost figures are echoed next to the row as text. common.js
  // addressed those with `.parent().parent().nextAll('span:first')` and
  // `nextAll('span:last.span-cost-price')` — the fixed-depth walking that made
  // this form un-redesignable. Here the row is found structurally and the two
  // spans by class within it, so the markup can change without silently
  // writing the stock figure into the wrong element.
  // now is the hover's current stock, which an edit's saved line also shows
  // beside the stock it was sold from; max its Max qty (stockLimit), shown
  // only where that is more than the stock now.
  function saleSpans(el) {
    var row = el && el.closest('.nested-fields, [data-line-row], tr');
    return {
      stock: row ? row.querySelector('.product-stock') : null,
      cost:  row ? row.querySelector('.span-cost-price') : null,
      now:   row ? row.querySelector('.line-current-stock') : null,
      max:   row ? row.querySelector('.line-stock-limit') : null
    };
  }

  function fmtStock(v) {
    var n = num(v);
    return isNaN(n) ? '' : n.toLocaleString(undefined, { maximumFractionDigits: 2 });
  }

  function set_sale(value, id) {
    var prefix = rowPrefix(id, '_product_id');
    if (!prefix) return;
    // One line per product, as on a purchase (set_cost).
    if (lineAlreadyHas(byId(id))) return;

    getJSON('/products/get_product_data', {
      product_id: value,
      order_id: val('#purchase_sale_detail_order_id'),
      purchase_id: val('#purchase_sale_detail_id'),
      voucher_type: val('#voucher_type'),
      transaction_type: 'sale',
      branch_id: branchId(),
      sale_id: val('#purchase_sale_detail_reference_no'),
      type: val('#purchase_sale_detail_transaction_type')
    }).then(function (result) {
      var sale = byId(prefix + '_sale_price');
      var qty  = byId(prefix + '_quantity');
      var cmt  = byId(prefix + '_comment');
      var gst  = byId(prefix + '_gst');
      var gstA = byId(prefix + '_gst_amount');

      if (sale) {
        sale.value = result.sale;
        sale.setAttribute('min', result.cost);
        checkLineLimit(sale);
        var taxiRow = sale.closest('.taxi-route-line');
        if (taxiRow) {
          var fixedRate = taxiRow.querySelector('.cost-price-fixed');
          if (fixedRate) fixedRate.value = result.sale;
        }
      }
      if (qty)  qty.value = 1;
      if (cmt)  cmt.value = result.stock;
      if (gst)  gst.value = result.gst;
      if (gstA) gstA.value = (num(result.sale) / 100) * num(result.gst);

      var spans = saleSpans(cmt || sale);
      var limit = paintLineStock(spans, value, result.stock);
      if (spans.cost)  spans.cost.textContent = result.cost;

      // Selling below zero stock is blocked, except for the system types that
      // do not carry stock at all. Same list as common.js. Not on a sale
      // return: it takes stock back, often of a product sold out. On an edit,
      // what the saved line holds counts (limit), as the edit puts it back.
      var saleReturn = val('#voucher_type') === 'SaleReturn';
      var stockless = ['batha', 'FastFood', 'Factory', 'SaleMan', 'OilStation'];
      if (!saleReturn && limit <= 0 && stockless.indexOf(result.sys_type) === -1) {
        window.alert('Stock less then 0 please Add Stock first');
        var removes = all('a.remove_fields.return.dynamic');
        if (removes.length) removes[removes.length - 1].click();
        var addBack = one('a.add_fields.new_product');
        if (addBack) addBack.click();
        return;
      }

      if (typeof window.syncTaxiRouteLineTotals === 'function' && document.querySelector('.taxi-route-line')) {
        window.syncTaxiRouteLineTotals();
      } else {
        costUpdateReturn();
      }

      // A product tracked by serial number opens its warranty row on every
      // pick, as on a purchase (set_cost) -- not only when the line picked on
      // was the last one. Not for a return line on a sales invoice, but on a
      // sale return, whose lines are all return lines and whose serials are
      // the units taken back.
      var type = byId(prefix + '_purchase_sale_type');
      var returnLine = type && type.value === 'Return_type';
      if (result.serial && (!returnLine || saleReturn)) {
        addSerialRow(value, result.warranty_list);
      }
      updateSerialCounts();

      // Auto-advance to a fresh line, but never for a return line.
      var stocks = all('.stock');
      var lastStock = stocks[stocks.length - 1];
      if (lastStock && !isNaN(lastStock.valueAsNumber) && !returnLine) {
        var addProduct = one('a.add_fields.new_product');
        if (addProduct) addProduct.click();
        focusNextLine(id);
      }
    }).catch(function () { window.alert('something wrong!'); });
  }

  // The Expenses strip on the voucher. Each amount field carries .expense and
  // onchange/onkeyup="expense_total()"; the sum is written into #expense_total
  // in the section's own header.
  //
  // common.js summed these with parseInt(item, 10), which TRUNCATES: a 12.50
  // expense counted as 12, and a strip of them understated the total by up to
  // a rupee each. Ported with num() (parseFloat, NaN-safe) like every other
  // total here, and formatted to 2dp so it matches the figures around it.
  //
  // Rows hidden by the remove button are skipped, for the same reason the
  // invoice lines are.
  function expense_total() {
    var sum = 0;
    all('.expense').forEach(function (input) {
      if (rowHidden(input, 2)) return;
      sum += num0(input.value);
    });
    setText('#expense_total', sum.toFixed(2));

    // Salesman commission is recalculated off the expense strip.
    if (val('#pos_setting_sys_type') === 'SaleMan' &&
        typeof window.saleCostUpdateReturn === 'function') {
      try { window.saleCostUpdateReturn('commission with perc salesman'); }
      catch (err) { /* not a salesman voucher */ }
    }
  }

  // The submit guard, wired to both Save buttons as
  // onclick="return save_sale()". Returning false cancels the submit.
  //
  // Its one real job is dropping a trailing BLANK line before submit: set_sale
  // adds the next row eagerly, so a finished invoice always ends with an empty
  // one. The rest of common.js's version was a quantity/serial cross-check
  // whose only consequence — the alert and `return_type = false` — is commented
  // out there, so it can neither pass nor fail; it is not reproduced.
  function save_sale() {
    if (!linesPicked()) return false;
    if (!trackedSerialsComplete()) return false;
    if (!returnSerialsTicked()) return false;
    var sysType = val('#pos_setting_sys_type');
    if (sysType === 'HousingScheme' || sysType === 'Tower') return true;

    // Only the LAST row is a candidate, and only when it is genuinely empty.
    //
    // common.js decided this from the .stock probe alone (falling back to
    // .quantity-price only when no .stock field exists at all). That is wrong
    // on a row where the user typed a quantity and a price but the product
    // select never populated .stock: isNaN(stock) is true, so the row was
    // removed on submit and its money left the invoice silently. Verified —
    // a 750.00 line vanished and the bill went to 0.00.
    //
    // So: require the whole row to be blank before dropping it.
    // Line rows only. The last .nested-fields on the page is not necessarily a
    // line: Follow up, Expense and Warranty rows come after the lines, so a
    // trailing one was taken for the blank line and REMOVED (the expense or
    // follow-up the user had just filled in was dropped) while the real blank
    // line stayed and its required fields stopped the submit.
    var rows = all('.nested-fields').filter(function (r) {
      return !r.hidden && !r.hasAttribute('data-line-skipped') &&
             r.querySelector('.quantity-price, .quantity-price-return');
    });
    var last = rows[rows.length - 1];
    if (!last) return true;

    var hasValue = ['.quantity-price', '.cost-price', '.total-cost-price', '.stock']
      .some(function (sel) {
        var f = last.querySelector(sel);
        return f && String(f.value).trim() !== '' && num(f.value) !== 0;
      });
    var picked = last.querySelector('select.product');
    if (picked && picked.value) hasValue = true;

    if (!hasValue) {
      var rm = last.querySelector('a.remove_fields');
      if (rm) rm.click();
    }
    return true;
  }

  function set_sys_user_balance(value, position, onComplete) {
    getJSON('/sys_users/sys_user_balance', { sys_user_id: value })
      .then(function (result) {
        var el = byId(position);
        // Opt-in formatting only (see setText): ~20 forms call this, and not
        // all of their readers strip commas.
        if (el) el.textContent = el.dataset.format === 'money' ? fmtMoney(result.balance) : result.balance;
        window.ledgerUserCreditLimit = result.credit_limit;
        updateLedgerCreditLimitRemaining();
        if (typeof onComplete === 'function') onComplete(result);
      })
      .catch(function () {
        var el = byId('sys_user_balance');
        if (el) el.innerHTML = 0.0;
        window.ledgerUserCreditLimit = null;
        updateLedgerCreditLimitRemaining();
        window.alert('Please select Customer/Supplier!');
      });
  }

  // --- Production formula (productions#new / #edit) ------------------------
  // Same family, different form: the production formula totals its material
  // rows into #production_cost_price / #production_sale_price.
  //
  // Total cost and Sale price are whole rupees (rounded half up): the columns
  // they save to, productions.cost_price / sale_price, are decimal(10) with no
  // scale, so the database rounded them anyway -- the form showed 337.50 and
  // saved 338. Each row's own totals stay exact.
  //
  // Sale price is a suggestion: the materials' sale value (their total cost
  // when none has a sale price). Once a price is typed it is left alone, and a
  // saved formula opens with its saved price -- this used to run on page load
  // and on every material keystroke and put back the materials' figure, so a
  // price rounded by hand came back unrounded on each edit.
  function materialCostUpdate() {
    var costs = all('.cost-price');
    var qtys  = all('.quantity-price');
    var sales = all('.sale-price');
    var totCost = all('.total-cost-price');
    var totSale = all('.total-sale-price');
    var costSum = 0;
    var saleSum = 0;

    for (var i = 0; i < costs.length; i++) {
      // A row marked for destruction is not part of the formula. Same test the
      // invoice totals use, for the same reason: these lists are collected by
      // class across the whole form and pair up BY INDEX, so a removed row
      // that is merely hidden still occupies its slot and would otherwise keep
      // contributing its money.
      if (rowHidden(costs[i], 3)) continue;
      var qty = num(qtys[i] && qtys[i].value);
      var rowCost = num(costs[i].value) * qty;
      if (isNaN(rowCost)) continue;
      costSum += rowCost;
      if (totCost[i]) totCost[i].value = rowCost.toFixed(2);
      if (sales[i]) {
        var rowSale = num(sales[i].value) * qty;
        if (!isNaN(rowSale)) {
          saleSum += rowSale;
          if (totSale[i]) totSale[i].value = rowSale.toFixed(2);
        }
      }
    }

    // The operation cost is part of what one unit costs to make, so it goes on
    // top of the materials. Its box called the invoice remaingUpdate(), which
    // does nothing here, so changing it never moved the total -- in common.js
    // as well.
    var operation = num(val('#production_operation_cost'));
    if (!isNaN(operation)) costSum += operation;

    // Rounded once, from the exact sum (toFixed(2) first so 337.4999999 of
    // float arithmetic is 337.5, as the database's DECIMAL has it).
    var cost = Math.round(Number(costSum.toFixed(2)));
    setVal('#production_cost_price', cost);
    // The DISPLAYED total too, not just the hidden field: with no material
    // rows left the tile kept whatever it last showed.
    setText('.production_cost_price', cost);

    var saleField = document.querySelector('#production_sale_price');
    if (saleField && saleField.dataset.typed !== '1') {
      var suggested = saleSum > 0 ? Math.round(Number(saleSum.toFixed(2))) : cost;
      saleField.value = suggested ? suggested : '';
    }
  }

  // The formula's Sale price, typed by hand: materialCostUpdate leaves it
  // alone from then on. Emptied, it is filled from the materials again.
  if (!window.__productionSalePriceBound) {
    window.__productionSalePriceBound = true;
    document.addEventListener('input', function (e) {
      var field = e.target;
      if (!field || field.id !== 'production_sale_price') return;
      if (String(field.value).trim() === '') {
        delete field.dataset.typed;
        materialCostUpdate();
      } else {
        field.dataset.typed = '1';
      }
    });
  }

  // The production form's own remaingUpdate: the operation cost feeds the
  // displayed cost price. common.js reuses the invoice remaingUpdate() name
  // here, and that function no-ops harmlessly when the invoice fields are
  // absent, so the behaviour is unchanged — materialCostUpdate is what
  // actually totals this form.
  function productionRowPrefix(id, suffix) {
    var parts = String(id).split('production_materials_attributes_');
    if (parts.length < 2) return null;
    return 'production_materials_attributes_' + parts[1].split(suffix)[0];
  }

  function fillMaterialRow(prefix, result) {
    var sale = byId(prefix + '_sale_price');
    var cost = byId(prefix + '_cost_price');
    var qty  = byId(prefix + '_quantity');
    if (sale) sale.value = result.sale;
    if (cost) cost.value = result.cost;
    if (qty)  qty.value = 1;
  }

  function set_material_sale(value, id) {
    var prefix = productionRowPrefix(id, '_item_id');
    if (!prefix) return;
    getJSON('/items/get_item_data', { item_id: value })
      .then(function (result) { fillMaterialRow(prefix, result); materialCostUpdate(); })
      .catch(function () { window.alert('something wrong!'); });
  }

  function set_material_product_sale(value, id) {
    var prefix = productionRowPrefix(id, '_product_id');
    if (!prefix) return;
    getJSON('/products/get_product_data', { product_id: value })
      .then(function (result) { fillMaterialRow(prefix, result); materialCostUpdate(); })
      .catch(function () { window.alert('something wrong!'); });
  }

  // --- export --------------------------------------------------------------
  // The markup calls these through inline onchange/onkeyup attributes, which
  // resolve against `window`, so they have to be globals.
  //
  // Never overwrite an existing definition: on the Bootstrap shell common.js is
  // already loaded and is the authority there. This file only fills the gap.
  var exports = {
    vaToFloat: vaToFloat,
    saleOtherPaymentsCreditSum: saleOtherPaymentsCreditSum,
    taxiSaleOtherPaymentsCreditSum: saleOtherPaymentsCreditSum,
    newBalancePurchaseSaleDetails: newBalancePurchaseSaleDetails,
    updateLedgerCreditLimitRemaining: updateLedgerCreditLimitRemaining,
    remaingUpdate: remaingUpdate,
    remaingUpdateAmount: remaingUpdateAmount,
    costUpdate: costUpdate,
    costUpdateReturn: costUpdateReturn,
    set_cost: set_cost,
    set_raw_cost: set_raw_cost,
    set_sale: set_sale,
    save_sale: save_sale,
    expense_total: expense_total,
    set_sys_user_balance: set_sys_user_balance,
    materialCostUpdate: materialCostUpdate,
    set_material_sale: set_material_sale,
    set_material_product_sale: set_material_product_sale
  };

  Object.keys(exports).forEach(function (name) {
    if (typeof window[name] !== 'function') window[name] = exports[name];
  });

  // The serial picker in a Product warranties row (see addSerialRow): a pick is
  // appended to that row's Serials box and leaves the list, so it cannot be
  // entered twice. The picker itself has no name and never submits. Delegated,
  // and bound once, because rows are added after load.
  if (!window.__billingSerialPickerBound) {
    window.__billingSerialPickerBound = true;
    document.addEventListener('change', function (e) {
      var picker = e.target;
      if (!picker.matches) return;

      // The row's product changed by hand: list THAT product's serials.
      if (picker.matches('.product-warranty-row select[name$="[product_id]"]')) {
        var pRow = picker.closest('.product-warranty-row');
        // The row now counts against the new product's quantity.
        updateSerialCount(pRow);
        // What the server refused was for the old product: ask again, and
        // take out what the new one refuses.
        var pBox = serialEntryBox(pRow);
        if (pBox && !pBox.hidden && serialLines(pBox).length) {
          pRow.serialRefusals = null;
          setSerialNotice(pRow, '', 'data-serial-removed');
          flagSerials();
          tidySerials(pRow, { scan: false });
        }
        loadSerialChecks(pRow);
        if (!pRow.querySelector('select[data-serial-picker]')) return;
        if (pRow.dataset.serialsFor === String(picker.value)) return;
        pRow.dataset.serialsFor = String(picker.value);
        if (!picker.value) { fillSerialPicker(pRow, ''); return; }
        getJSON('/products/get_product_data', { product_id: picker.value, transaction_type: 'sale' })
          .then(function (result) { fillSerialPicker(pRow, result.warranty_list); })
          .catch(function () { /* the box still takes typed serials */ });
        return;
      }

      if (!picker.matches('select[data-serial-picker]') || !picker.value) return;
      var row = picker.closest('.product-warranty-row');
      var box = row && row.querySelector('textarea');
      if (!box) return;
      var serial = picker.value;
      var lines = box.value.split(/\r?\n/).map(function (s) { return s.trim(); }).filter(Boolean);
      // The units sold already have their serials: the pick stays in the
      // list, to be picked once the quantity is raised.
      var limit = saleSerialLimit(row, box);
      if (limit && lines.indexOf(serial) === -1 && lines.length + 1 > limit.room) {
        picker.selectedIndex = 0;
        picker.dispatchEvent(new Event('change', { bubbles: true }));
        setSerialNotice(row, 'Not added — ' + overSaleUnits(limit) + ': ' + serial + '.');
        return;
      }
      if (lines.indexOf(serial) === -1) lines.push(serial);
      box.value = lines.join('\n');
      picker.remove(picker.selectedIndex);
      picker.selectedIndex = 0;
      if (picker.options.length === 1) picker.options[0].text = 'No serials in stock';
      // Repaints the custom dropdown; the value is blank now, so this handler
      // returns straight away on the echo.
      picker.dispatchEvent(new Event('change', { bubbles: true }));
      // Another row of the same product may still offer it.
      dropTakenFromPickers();
      updateSerialCount(row);
      // Checked as a typed serial is: the list can be older than the stock.
      tidySerials(row, { scan: false });
    });

    // Typed serials are counted, and a line's figures checked, as they are typed.
    document.addEventListener('input', function (e) {
      if (!e.target.matches) return;
      if (e.target.matches('.product-warranty-row textarea')) {
        var tRow = e.target.closest('.product-warranty-row');
        updateSerialCount(tRow);
        flagSerials();
        syncSerialTicks(tRow);
        matchReturnQuantity(tRow);
        // Scanned or pasted, then left alone: checked once the keys stop, so
        // a refused serial does not wait in the box for Enter or a blur.
        // Typed by hand, it waits for those (serialPauseChecks).
        if (e.target.matches('textarea[data-serial-entry]') && !e.target.hidden) {
          var tBox = e.target;
          if (!serialLines(tBox).length) setSerialNotice(tRow, '', 'data-serial-removed');
          noteSerialInput(tBox, e);
          window.clearTimeout(tRow.serialCheckTimer);
          tRow.serialCheckTimer = window.setTimeout(function () {
            if (serialPauseChecks(tBox)) tidySerials(tRow, { scan: false });
          }, SERIAL_CHECK_PAUSE);
        }
      }
      if (e.target.matches('[data-line-row] input[type="number"]')) checkLineLimit(e.target);
      // A line's quantity is what a purchase row's serials are counted against.
      if (e.target.matches('[data-line-row] .quantity-price')) updateSerialCounts();
    });

    // A line's product changing moves its quantity to another product's count.
    // The product it left loses an auto-opened row with nothing entered.
    document.addEventListener('change', function (e) {
      if (!e.target.matches || !e.target.matches('[data-line-row] select[name$="[product_id]"]')) return;
      pruneSerialRows();
      updateSerialCounts();
    });

    // Return serial ticks: a tick writes the box; the party (or a Damage's
    // invoice) changing lists each row's serials again, as they are narrowed
    // to it.
    document.addEventListener('change', function (e) {
      if (!e.target.matches) return;
      if (e.target.matches('.product-warranty-row input[data-serial-tick]')) {
        e.target.closest('[data-serial-checks]').dataset.found = '';
        applySerialTicks(e.target.closest('.product-warranty-row'));
      } else if ((e.target.matches('select[name$="[sys_user_id]"]') || isReturnSource(e.target)) &&
                 one('[data-serial-checks]')) {
        all('.product-warranty-row').forEach(loadSerialChecks);
      }
    });
    // Check all / Uncheck all: every serial the finder matches, drawn or not.
    document.addEventListener('click', function (e) {
      var btn = e.target.closest && e.target.closest('[data-serial-checks-all], [data-serial-checks-none]');
      if (!btn || btn.disabled) return;
      var row = btn.closest('.product-warranty-row');
      row.querySelector('[data-serial-checks]').dataset.found = '';
      setSerialsTicked(row, matchingSerials(row), btn.hasAttribute('data-serial-checks-all'));
    });
    // The finder narrows the ticks as it is typed, and ticks the serial it
    // names once the keys pause — a scan without Enter, told from a hand by
    // its key gaps (SERIAL_SCAN_GAP), is taken whole there; its Enter ticks
    // at once and must not submit.
    document.addEventListener('input', function (e) {
      if (!e.target.matches || !e.target.matches('input[data-serial-checks-filter]')) return;
      var finder = e.target;
      var row = finder.closest('.product-warranty-row');
      var now = Date.now();
      if (!finder.value) finder.byHand = false;
      else if (finder.lastKeyAt && now - finder.lastKeyAt >= SERIAL_SCAN_GAP) finder.byHand = true;
      finder.lastKeyAt = finder.value ? now : 0;
      row.querySelector('[data-serial-checks]').dataset.found = '';
      drawSerialChecks(row);
      window.clearTimeout(finder.findTimer);
      finder.findTimer = window.setTimeout(function () {
        tickFoundSerial(finder, !finder.byHand && finder.value.trim().length >= SERIAL_SCAN_MIN);
      }, SERIAL_FIND_PAUSE);
    });
    document.addEventListener('keydown', function (e) {
      if (e.key !== 'Enter' || !e.target.matches || !e.target.matches('input[data-serial-checks-filter]')) return;
      e.preventDefault();
      window.clearTimeout(e.target.findTimer);
      tickFoundSerial(e.target, true);
    });

    // Lines picked from the invoice: a line's tick, Tick all / Untick all,
    // and the bar's finder, which takes a scan as the serial finder does.
    // Removing an invoice line takes it off the bar's count.
    document.addEventListener('change', function (e) {
      if (!e.target.matches || !e.target.matches('[data-line-row] input[data-line-pick-tick]')) return;
      setLinePicked(e.target.closest('[data-line-row]'), e.target.checked);
      pickSaid(linePickBar(), '', false);
      syncLinePick();
    });
    document.addEventListener('click', function (e) {
      if (!e.target.closest) return;
      var btn = e.target.closest('[data-line-pick-all], [data-line-pick-none]');
      if (btn && !btn.disabled) {
        var on = btn.hasAttribute('data-line-pick-all');
        pickLines().forEach(function (line) { setLinePicked(line, on); });
        pickSaid(linePickBar(), '', false);
        syncLinePick();
      }
      if (e.target.closest('[data-line-row][data-line-pick-row] .remove_fields')) window.setTimeout(syncLinePick, 0);
    });
    document.addEventListener('input', function (e) {
      if (!e.target.matches || !e.target.matches('input[data-line-pick-find]')) return;
      var finder = e.target;
      var now = Date.now();
      if (!finder.value) finder.byHand = false;
      else if (finder.lastKeyAt && now - finder.lastKeyAt >= SERIAL_SCAN_GAP) finder.byHand = true;
      finder.lastKeyAt = finder.value ? now : 0;
      window.clearTimeout(finder.findTimer);
      renderPickMenu(finder);
      finder.findTimer = window.setTimeout(function () {
        pickFound(finder, !finder.byHand && finder.value.trim().length >= SERIAL_SCAN_MIN);
        if (pickMenuOpen(pickMenu(finder))) renderPickMenu(finder);
      }, SERIAL_FIND_PAUSE);
    });
    document.addEventListener('keydown', function (e) {
      if (!e.target.matches || !e.target.matches('input[data-line-pick-find]')) return;
      var finder = e.target;
      if (e.key === 'ArrowDown' || e.key === 'ArrowUp') {
        e.preventDefault();
        movePickMenu(finder, e.key === 'ArrowDown' ? 1 : -1);
        return;
      }
      if (e.key === 'Escape' && pickMenuOpen(pickMenu(finder))) {
        e.preventDefault();
        closePickMenu(finder);
        return;
      }
      if (e.key !== 'Enter') return;
      e.preventDefault();
      window.clearTimeout(finder.findTimer);
      var opt = activePickOpt(finder);
      if (opt) { pickFromMenu(finder, opt); return; }
      pickFound(finder, true);
      if (pickMenuOpen(pickMenu(finder))) renderPickMenu(finder);
    });
    // The finder's list: open on focus or a click in the finder, an option
    // picked with the mouse (mousedown, so the finder keeps the focus), shut
    // when the focus leaves.
    document.addEventListener('focusin', function (e) {
      if (e.target.matches && e.target.matches('input[data-line-pick-find]')) renderPickMenu(e.target);
    });
    document.addEventListener('focusout', function (e) {
      if (e.target.matches && e.target.matches('input[data-line-pick-find]')) closePickMenu(e.target);
    });
    document.addEventListener('mousedown', function (e) {
      if (!e.target.closest) return;
      var finder = e.target.closest('input[data-line-pick-find]');
      if (finder && document.activeElement === finder && !pickMenuOpen(pickMenu(finder))) renderPickMenu(finder);
      if (!e.target.closest('[data-line-pick-menu]')) return;
      e.preventDefault();
      var opt = e.target.closest('.crm-cs-opt');
      finder = e.target.closest('.crm-line-pick-find-wrap').querySelector('input[data-line-pick-find]');
      if (opt && finder) pickFromMenu(finder, opt);
    });
    document.addEventListener('mouseover', function (e) {
      var opt = e.target.closest && e.target.closest('[data-line-pick-menu] .crm-cs-opt');
      if (!opt || opt.classList.contains('is-active')) return;
      Array.prototype.forEach.call(opt.parentNode.querySelectorAll('.crm-cs-opt.is-active'),
        function (o) { o.classList.remove('is-active'); });
      opt.classList.add('is-active');
    });

    // Serials: Enter in the box checks it (on keyup, once the newline is in,
    // as legacy did), and so does leaving it; Generate, or Enter in its
    // fields, fills it — the generator's own Enter must not submit the form.
    document.addEventListener('keyup', function (e) {
      if (e.key !== 'Enter' || !e.target.matches || !e.target.matches('textarea[data-serial-entry]')) return;
      tidySerials(e.target.closest('.product-warranty-row'));
    });

    // A phone's IMEI 2 / serial / EID inputs: kept in the hidden field as
    // typed, each checked as what it is. Enter (a scanner sends one after
    // each scan) goes to the next input rather than submitting the voucher.
    document.addEventListener('input', function (e) {
      if (!e.target.matches || !e.target.matches('input[data-unit-for]')) return;
      checkUnitInput(e.target);
      writeUnitDetails(e.target.closest('.product-warranty-row'));
    });
    document.addEventListener('keydown', function (e) {
      if (e.key !== 'Enter' || !e.target.matches || !e.target.matches('input[data-unit-for]')) return;
      e.preventDefault();
      var inputs = Array.prototype.slice.call(
        e.target.closest('[data-unit-list]').querySelectorAll('input[data-unit-for]'));
      var next = inputs[inputs.indexOf(e.target) + 1];
      if (next) next.focus();
    });
    document.addEventListener('change', function (e) {
      if (!e.target.matches || !e.target.matches('textarea[data-serial-entry]')) return;
      tidySerials(e.target.closest('.product-warranty-row'), { scan: false });
    });

    // Save (a click, or Enter in a field, which clicks the first submit
    // button) waits for the check of serials no check has seen yet: Save
    // pressed straight after typing went out before the check that leaving
    // the box started had answered, so a refused serial reached the server.
    // Caught here, before the button's own onclick (save_sale) and
    // rails-ujs; the click is made again once the boxes are checked, and
    // only if nothing was taken out — else the notes say what went.
    document.addEventListener('click', function (e) {
      var btn = e.target.closest && e.target.closest('input[type="submit"], button[type="submit"]');
      if (!btn || !btn.form || btn.serialsCleared) return;
      var rows = uncheckedSerialRows(btn.form);
      if (!rows.length) return;
      e.preventDefault();
      e.stopPropagation();
      // Counted per row, not read from these checks' answers: the check that
      // leaving the box started may be the one that takes a serial out, and
      // this one then finds the box already tidied.
      var marks = rows.map(function (row) { return row.serialsTakenOut || 0; });
      Promise.all(rows.map(function (row) { return tidySerials(row, { scan: false }); })).then(function () {
        var first = rows.filter(function (row, i) { return (row.serialsTakenOut || 0) !== marks[i]; })[0];
        if (first) {
          first.scrollIntoView({ block: 'center' });
          serialEntryBox(first).focus();
          return;
        }
        btn.serialsCleared = true;
        try { btn.click(); } finally { btn.serialsCleared = false; }
      });
    }, true);
    document.addEventListener('keydown', function (e) {
      if (e.key !== 'Enter' || !e.target.closest || !e.target.closest('[data-serial-gen]')) return;
      e.preventDefault();
      generateSerials(e.target.closest('.product-warranty-row'));
    });
    document.addEventListener('click', function (e) {
      var gen = e.target.closest && e.target.closest('[data-gen-run]');
      if (gen) { e.preventDefault(); generateSerials(gen.closest('.product-warranty-row')); }
    });

    // Removing a warranty row frees its Serials box from `required` and from
    // its problems (and another row's serial is no longer on two rows);
    // removing a line changes a product's quantity. crm_scaffold.js removes
    // the row on the same click, so act once that handler has run.
    document.addEventListener('click', function (e) {
      if (!e.target.closest) return;
      if (e.target.closest('.product-warranty-row .remove_fields')) {
        window.setTimeout(function () { syncSerialRequired(); flagSerials(); }, 0);
      }
      if (e.target.closest('[data-line-row] .remove_fields')) {
        window.setTimeout(function () { pruneSerialRows(); updateSerialCounts(); }, 0);
      }
    });
  }

  // --- Branches (two or more; shared/_branch_field) -------------------------
  // The voucher's branch, '' on a form without one. Every stock figure the
  // lines read is that branch's (get_product_data / get_item_data).
  function branchId() {
    var sel = one('select[data-branch-select]');
    return sel ? sel.value : '';
  }

  // A sale line's product options carry each branch's stock
  // (data-branch-stock, voucher_index_helper): the hint shows the voucher's
  // branch's, and one it has none of cannot be picked (set_sale would refuse
  // it) -- unless it is the line's own product, on an edit.
  function paintBranchStock() {
    var branch = branchId();
    if (!branch) return;
    all('select[name$="[product_id]"] option[data-branch-stock]').forEach(function (o) {
      var stocks;
      try { stocks = JSON.parse(o.getAttribute('data-branch-stock')); } catch (e) { return; }
      var qty = num(stocks[branch] || 0) || 0;
      var price = o.getAttribute('data-hint-price');
      o.setAttribute('data-hint', 'Stock ' + fmtQty(qty) + (price ? ' · ' + price : ''));
      if (qty <= 0) o.setAttribute('data-hint-tone', 'danger'); else o.removeAttribute('data-hint-tone');
      // None in the branch: not listed (the line's own pick stays).
      o.hidden = o.disabled = qty <= 0 && !o.selected;
    });
  }

  // The branch was changed: the lines already picked read their stock again,
  // for the quantity cap (costUpdateReturn) and the Stock column.
  function refreshBranchLineStock() {
    paintBranchStock();
    var sale = val('#voucher_type') === 'Sale';
    all('[data-line-row]').forEach(function (line) {
      if (lineGone(line)) return;
      var sel = line.querySelector('select[name$="[product_id]"]');
      var type = line.querySelector('[name$="[purchase_sale_type]"]');
      if (!sel || !sel.value || (type && type.value === 'Return_type')) return;
      getJSON('/products/get_product_data', { product_id: sel.value, transaction_type: sale ? 'sale' : 'purchase',
                                              voucher_type: val('#voucher_type'), branch_id: branchId() })
        .then(function (result) {
          var cmt = sale ? line.querySelector('[name$="[comment]"]') : null;
          if (cmt) cmt.value = result.stock;
          // A sale line's cap and hover follow the branch (paintLineStock).
          var spans = saleSpans(sel);
          if (sale) paintLineStock(spans, sel.value, result.stock);
          else if (spans.stock) spans.stock.textContent = result.stock;
          try { costUpdateReturn(); } catch (e) { /* totals follow on the next edit */ }
        })
        .catch(function () { /* the figure stays as it was */ });
    });
  }

  document.addEventListener('change', function (e) {
    if (e.target && e.target.matches && e.target.matches('select[data-branch-select]')) refreshBranchLineStock();
  });
  // A line added after the branch changed is drawn from the page's template,
  // with the stock of the branch the page opened on: paint it once it is in.
  document.addEventListener('click', function (e) {
    if (e.target && e.target.closest && e.target.closest('a.add_fields')) setTimeout(paintBranchStock, 0);
  });

  // First paint: the page may render with rows already on it (an edit, or a
  // validation re-render), and those totals are written by JS, not by the
  // server. common.js's callers do the same on ready.
  function prime() {
    paintBranchStock();
    // A return made from an invoice opens with its lines unticked.
    initLinePick();
    if (byId('purchase_sale_detail_total_bill')) {
      try { costUpdateReturn(); } catch (e) { /* no line items yet */ }
    }
    if (byId('production_cost_price')) {
      // A saved formula (or a re-rendered one) opens with the price it has:
      // that counts as typed, so the materials do not overwrite it.
      var saleField = byId('production_sale_price');
      if (saleField && num(saleField.value)) saleField.dataset.typed = '1';
      try { materialCostUpdate(); } catch (e) { /* no material rows yet */ }
    }
    // An edit opens with serials already on the rows: keep them out of the
    // pickers, and count them. Save does not check them again
    // (uncheckedSerialRows): the voucher holds them.
    all('.product-warranty-row').forEach(function (row) {
      var box = serialEntryBox(row);
      if (box) row.serialsChecked = box.value;
    });
    dropTakenFromPickers();
    syncSerialRequired();
    updateSerialCounts();
    // A return's rows list what each may take back, ticked as the box holds.
    all('.product-warranty-row').forEach(loadSerialChecks);
    openSerialRowsForLines();
  }
  if (document.readyState === 'loading') {
    document.addEventListener('DOMContentLoaded', prime);
  } else {
    prime();
  }
})();
