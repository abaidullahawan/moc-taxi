/*
 * Restaurant screens (app/views/restaurant/). Vanilla DOM: Alpine, jQuery and
 * Bootstrap's JS do not load on the Tailwind shell. Each part returns at once
 * when its markup is not on the page.
 *
 *   [data-rst-since]   floor tiles / kitchen tickets: "12 min" kept current
 *   [data-rst-menu]    order screen: the product grid, fetched per category
 *                      or search from FloorController#menu
 *   [data-rst-cart]    order screen: the cart -- new lines, +/-, totals, a new
 *                      counter order's type (takeaway / delivery), and the
 *                      Pay dialog (quick amounts, change, discount)
 *   [data-rst-open]    opens the <dialog> it names (pay, more, transfer, cancel)
 *   [data-rst-void]    opens the void dialog for one line
 *   [data-rst-print-frame] a KOT / receipt printing in a hidden frame
 *                      (restaurant/shared/_printed)
 *   [data-rst-board]   kitchen: the board refetched every 10 seconds
 *
 * Every figure shown here is for the person at the till; the server works
 * each one out again from the order when the form is sent.
 */
(function () {
  'use strict';

  var money = function (value) {
    return (Math.round(value * 100) / 100).toLocaleString('en-US', { minimumFractionDigits: 2, maximumFractionDigits: 2 });
  };
  var num = function (value) {
    var parsed = parseFloat(value);
    return isNaN(parsed) ? 0 : parsed;
  };
  var round2 = function (value) { return Math.round(value * 100) / 100; };
  // An adjustment as a fixed amount or a percentage of base, to the whole
  // rupee (Restaurant.charge_for). round2 first so 12.4999999 from float
  // arithmetic is 12.5, as BigDecimal has it, before rounding half up.
  var charge = function (kind, value, base) {
    return Math.round(round2(kind === 'percent' ? base * num(value) / 100 : num(value)));
  };

  // ---- elapsed time ----------------------------------------------------------
  function elapsed(since) {
    // As RestaurantHelper#rst_elapsed: "12 min", "2 h 05 m", "9 d 21 h".
    var minutes = Math.max(0, Math.floor((Date.now() - since) / 60000));
    if (minutes < 60) return minutes + ' min';
    if (minutes < 1440) {
      var rest = minutes % 60;
      return Math.floor(minutes / 60) + ' h ' + (rest < 10 ? '0' : '') + rest + ' m';
    }
    return Math.floor(minutes / 1440) + ' d ' + Math.floor((minutes % 1440) / 60) + ' h';
  }

  function tickTimers() {
    document.querySelectorAll('[data-rst-since]').forEach(function (el) {
      var since = Date.parse(el.getAttribute('data-rst-since'));
      if (isNaN(since)) return;
      el.textContent = elapsed(since);
      var late = el.getAttribute('data-rst-late');
      if (late) el.classList.toggle('is-late', Date.now() - since > num(late) * 60000);
    });
  }

  // A charge as the cart shows it beside its label: "10%" or "150.00".
  var chargeLabel = function (kind, value) {
    if (!num(value)) return '';
    return '(' + (kind === 'percent' ? (Math.round(num(value) * 100) / 100) + '%' : money(num(value))) + ')';
  };

  // The quick amounts under "Amount received": exact, then the notes a
  // customer is likely to hand over for this total.
  function cashAmounts(total) {
    var amounts = [round2(total)];
    [100, 500, 1000, 5000].forEach(function (note) {
      var amount = Math.ceil(total / note) * note;
      if (amount > total && amounts.indexOf(amount) === -1) amounts.push(amount);
    });
    return amounts.slice(0, 5);
  }

  // ---- order screen: cart ------------------------------------------------------
  function initCart(form) {
    var list = form.querySelector('[data-rst-lines]');
    var empty = form.querySelector('[data-rst-empty]');
    var template = document.getElementById('rst-line-template');
    var counter = 0;
    // Lines or details changed since the page loaded: leaving asks first.
    var dirty = false;
    var submitting = false;
    var markDirty = function () { dirty = true; };

    // Payment (a <dialog> inside the form).
    var pay = form.querySelector('[data-rst-pay]');
    var paid = pay && pay.querySelector('[data-rst-paid]');
    var paidTouched = false;
    var lastCashTotal = null;

    // A delivery's charge: the cart's field while it can be changed, else the
    // order's own (the totals row the page came with). Nothing on any other type.
    var deliveryInput = form.querySelector('[data-rst-delivery-charge]');
    var savedDeliveryRow = form.querySelector('[data-rst-delivery-saved]');
    var savedDelivery = savedDeliveryRow ? num(savedDeliveryRow.getAttribute('data-rst-delivery-saved')) : 0;
    function deliveryCharge() {
      if (form.dataset.orderType !== 'delivery') return 0;
      return round2(Math.max(0, deliveryInput ? num(deliveryInput.value) : savedDelivery));
    }

    function lineQty(line) {
      var input = line.querySelector('[data-rst-qty]');
      return input ? num(input.value) : num(line.getAttribute('data-qty'));
    }

    function recalc() {
      var subtotal = 0;
      var hasLines = false;
      list.querySelectorAll('[data-rst-line]').forEach(function (line) {
        var amount = round2(lineQty(line) * num(line.getAttribute('data-price')));
        subtotal += amount;
        if (lineQty(line) > 0) hasLines = true;
        var cell = line.querySelector('[data-rst-amount]');
        if (cell && line.querySelector('[data-rst-qty]')) cell.textContent = money(amount);
        line.classList.toggle('is-removed', !!line.querySelector('[data-rst-qty]') && lineQty(line) <= 0);
      });
      subtotal = round2(subtotal);
      var service = charge(form.dataset.serviceType, form.dataset.serviceValue, subtotal);
      // The discount is on the food and service, never the delivery charge
      // (Restaurant::Order#total).
      var discount = Math.min(charge(form.dataset.discountType, form.dataset.discountValue, subtotal + service), subtotal + service);
      var delivery = deliveryCharge();
      var total = round2(subtotal + service + delivery - discount);
      form.querySelector('[data-rst-subtotal]').textContent = money(subtotal);
      form.querySelector('[data-rst-service]').textContent = money(service);
      var serviceLabel = form.querySelector('[data-rst-service-label]');
      if (serviceLabel) serviceLabel.textContent = chargeLabel(form.dataset.serviceType, form.dataset.serviceValue);
      form.querySelector('[data-rst-discount]').textContent = '−' + money(discount);
      form.querySelector('[data-rst-total]').textContent = money(total);
      // A service charge or discount row only when there is one.
      var serviceRow = form.querySelector('[data-rst-row="service"]');
      if (serviceRow) serviceRow.hidden = !service;
      var discountRow = form.querySelector('[data-rst-row="discount"]');
      if (discountRow) discountRow.hidden = !discount;
      var deliveryRow = form.querySelector('[data-rst-row="delivery"]');
      if (deliveryRow) {
        deliveryRow.hidden = !delivery;
        deliveryRow.querySelector('[data-rst-delivery-amount]').textContent = money(delivery);
      }
      var payTotal = form.querySelector('[data-rst-pay-total]');
      if (payTotal) payTotal.textContent = money(total);
      if (empty) empty.hidden = list.querySelector('[data-rst-line]') !== null;
      // Nothing to hold, send or pay for on an empty cart.
      form.querySelectorAll('[data-rst-needs-lines]').forEach(function (button) { button.disabled = !hasLines; });
      updatePayment(total);
      updateCounts();
    }

    function updatePayment(total) {
      if (!pay) return;
      pay.querySelector('[data-rst-due]').textContent = money(total);
      // The amount received follows the total until the cashier types one.
      if (!paidTouched) paid.value = total.toFixed(2);
      if (total !== lastCashTotal) {
        lastCashTotal = total;
        var host = pay.querySelector('[data-rst-cash-list]');
        host.innerHTML = '';
        cashAmounts(total).forEach(function (amount, index) {
          var button = document.createElement('button');
          button.type = 'button';
          button.className = 'rst-cash-btn';
          button.setAttribute('data-rst-cash', amount);
          button.textContent = index === 0 ? 'Exact' : money(amount);
          host.appendChild(button);
        });
      }
      var difference = round2(num(paid.value) - total);
      var box = pay.querySelector('[data-rst-change-box]');
      pay.querySelector('[data-rst-change-label]').textContent =
        difference >= 0 ? 'Change to give back' : 'Short — goes on the customer’s account';
      pay.querySelector('[data-rst-change]').textContent = money(Math.abs(difference));
      box.classList.toggle('is-change', difference > 0);
      box.classList.toggle('is-short', difference < 0);
      pay.querySelectorAll('[data-rst-cash]').forEach(function (button) {
        button.classList.toggle('is-active', paidTouched && num(button.getAttribute('data-rst-cash')) === num(paid.value));
      });
    }

    if (pay) {
      var discountType = pay.querySelector('[data-rst-discount-type]');
      var discountValue = pay.querySelector('[data-rst-discount-value]');
      // The payment's discount is the order's: the cart's totals follow it.
      [discountType, discountValue].forEach(function (field) {
        field.addEventListener('input', function () {
          form.dataset.discountType = discountType.value;
          form.dataset.discountValue = discountValue.value;
          markDirty();
          recalc();
        });
      });
      // The service charge too (saved on the order with the cart).
      var serviceType = pay.querySelector('[data-rst-service-type]');
      var serviceValue = pay.querySelector('[data-rst-service-value]');
      if (serviceType && serviceValue) {
        [serviceType, serviceValue].forEach(function (field) {
          field.addEventListener('input', function () {
            form.dataset.serviceType = serviceType.value;
            form.dataset.serviceValue = serviceValue.value;
            markDirty();
            recalc();
          });
        });
      }
      paid.addEventListener('input', function () { paidTouched = true; recalc(); });
      pay.addEventListener('click', function (event) {
        var cash = event.target.closest('[data-rst-cash]');
        if (!cash) return;
        paid.value = num(cash.getAttribute('data-rst-cash')).toFixed(2);
        paidTouched = true;
        recalc();
      });
      // The amount is the field the cashier goes to.
      pay.addEventListener('rst:opened', function () { paid.focus(); paid.select(); });

      // Payment method: cash offers quick notes and change; a bank, card or
      // wallet is paid exact, so the amount goes back to the total.
      var isCashMethod = function () {
        var chosen = pay.querySelector('input[data-rst-method]:checked') || pay.querySelector('select[data-rst-method]');
        if (!chosen) return true;
        var option = chosen.tagName === 'SELECT' ? chosen.options[chosen.selectedIndex] : chosen;
        return !option || option.getAttribute('data-rst-cash-account') !== 'false';
      };
      var applyMethod = function (changed) {
        var cash = isCashMethod();
        var label = pay.querySelector('[data-rst-paid-label]');
        if (label) label.textContent = cash ? 'Cash received' : 'Amount received';
        pay.querySelector('[data-rst-cash-list]').hidden = !cash;
        if (changed && !cash) {
          paidTouched = false;
          recalc();
        }
      };
      pay.addEventListener('change', function (event) {
        if (event.target.matches('[data-rst-method]')) applyMethod(true);
      });
      applyMethod(false);
    }

    // ---- a new counter order's type: takeaway or delivery ----

    // What only a delivery shows (its phone and address, "Rider") and what
    // it does not ("Waiter").
    function showFor(type) {
      form.dataset.orderType = type;
      document.querySelectorAll('[data-rst-only]').forEach(function (el) { el.hidden = el.getAttribute('data-rst-only') !== type; });
      document.querySelectorAll('[data-rst-except]').forEach(function (el) { el.hidden = el.getAttribute('data-rst-except') === type; });
    }

    // ---- a delivery's payment: cash on delivery or advance ----
    // The Pay dialog says which one it is taking.
    function showDeliveryPayment() {
      var chosen = form.querySelector('[data-rst-delivery-payment]:checked');
      var text = document.querySelector('[data-rst-pay-note-text]');
      if (!chosen || !text) return;
      text.textContent = chosen.value === 'advance'
        ? 'Advance payment — taken before the rider leaves.'
        : 'Cash on delivery — the cash the rider collected.';
    }

    form.addEventListener('change', function (event) {
      if (event.target.matches('[data-rst-delivery-payment]')) showDeliveryPayment();
    });
    showDeliveryPayment();

    form.addEventListener('change', function (event) {
      if (!event.target.matches('[data-rst-type]')) return;
      showFor(event.target.value);
      recalc();
      if (event.target.value === 'delivery') {
        var phone = form.querySelector('#rst-delivery-phone');
        if (phone) phone.focus();
      }
    });

    initCustomerLookup(form);

    // ---- lines ----
    // How many of each dish the order holds: the badge on its menu card, and
    // the count beside "Current order".
    function updateCounts() {
      var counts = {};
      var total = 0;
      list.querySelectorAll('[data-rst-line]').forEach(function (line) {
        var qty = lineQty(line);
        if (qty <= 0) return;
        var id = line.getAttribute('data-product');
        counts[id] = (counts[id] || 0) + qty;
        total += qty;
      });
      document.querySelectorAll('[data-rst-product]').forEach(function (card) {
        var badge = card.querySelector('[data-rst-count]');
        var count = counts[card.getAttribute('data-rst-product')];
        if (!badge) return;
        badge.hidden = !count;
        badge.textContent = count ? '×' + Math.round(count * 1000) / 1000 : '';
        card.classList.toggle('is-in-cart', !!count);
      });
      var cartCount = document.querySelector('[data-rst-cart-count]');
      if (cartCount) cartCount.textContent = Math.round(total * 1000) / 1000;
    }
    document.addEventListener('rst:menu-loaded', function () { updateCounts(); });

    function addProduct(button) {
      var id = button.getAttribute('data-rst-product');
      // One more of a new line for this product with no note yet.
      var existing = Array.prototype.find.call(list.querySelectorAll('[data-rst-new]'), function (line) {
        return line.getAttribute('data-product') === id && !line.querySelector('[data-field="note"]').value;
      });
      if (existing) {
        var input = existing.querySelector('[data-rst-qty]');
        input.value = num(input.value) + 1;
      } else {
        var line = template.content.firstElementChild.cloneNode(true);
        var key = 'n' + Date.now() + '_' + (counter++);
        line.setAttribute('data-product', id);
        line.setAttribute('data-price', button.getAttribute('data-price'));
        line.querySelector('[data-rst-title]').textContent = button.getAttribute('data-title');
        line.querySelector('[data-rst-price]').textContent = money(num(button.getAttribute('data-price')));
        line.querySelectorAll('[data-field]').forEach(function (field) {
          field.name = 'lines[' + key + '][' + field.getAttribute('data-field') + ']';
        });
        line.querySelector('[data-field="product_id"]').value = id;
        list.appendChild(line);
        line.scrollIntoView({ block: 'nearest', behavior: 'smooth' });
      }
      button.classList.add('is-added');
      setTimeout(function () { button.classList.remove('is-added'); }, 350);
      markDirty();
      recalc();
    }

    form.addEventListener('click', function (event) {
      var noteToggle = event.target.closest('[data-rst-note-toggle]');
      if (noteToggle) {
        var note = noteToggle.parentElement.querySelector('.rst-note-input');
        noteToggle.hidden = true;
        note.hidden = false;
        note.focus();
        return;
      }
      var step = event.target.closest('[data-rst-step]');
      if (!step) return;
      var line = step.closest('[data-rst-line]');
      var input = line.querySelector('[data-rst-qty]');
      input.value = Math.max(0, num(input.value) + num(step.getAttribute('data-rst-step')));
      // A new line taken down to nothing is just dropped.
      if (line.hasAttribute('data-rst-new') && num(input.value) <= 0) line.remove();
      markDirty();
      recalc();
    });
    form.addEventListener('input', function (event) {
      if (event.target.closest('[data-rst-pay]')) return;
      markDirty();
      if (event.target.matches('[data-rst-qty], [data-rst-delivery-charge]')) recalc();
    });
    // Enter in a field does not send the cart as whatever button comes first
    // (Hold). In Payment it is Bill & print.
    form.addEventListener('keydown', function (event) {
      if (event.key !== 'Enter' || !event.target.matches('input')) return;
      event.preventDefault();
      if (pay && event.target.closest('[data-rst-pay]')) {
        var bill = pay.querySelector('[data-rst-bill-submit]');
        if (form.requestSubmit) form.requestSubmit(bill); else bill.click();
      }
    });
    form.addEventListener('submit', function () {
      submitting = true;
      // After the browser has read the clicked button's name/value.
      setTimeout(function () {
        form.querySelectorAll('button[type="submit"]').forEach(function (b) { b.disabled = true; });
      }, 0);
    });
    // Dishes tapped in and not held, sent or paid would be lost.
    window.addEventListener('beforeunload', function (event) {
      if (!dirty || submitting) return;
      event.preventDefault();
      event.returnValue = '';
    });

    document.addEventListener('click', function (event) {
      var product = event.target.closest('[data-rst-product]');
      if (product) addProduct(product);
    });

    recalc();

    // The floor's Pay, or a bill that was refused: the payment opens at once.
    if (pay && pay.hasAttribute('data-rst-autopen')) {
      pay.showModal();
      pay.dispatchEvent(new CustomEvent('rst:opened'));
      dropParams(['pay']);
    }
  }

  // ---- a delivery's phone and name: the saved customers that match ----
  // As the phone or the name is typed, orders#customers lists the customers
  // whose number (or name) holds it. Picking one fills the phone, name and
  // address and sets the cart's customer; a number that is exactly one
  // customer's is taken at once (name and address only where none was typed).
  // A number nobody has is said to be new: the server saves it as a customer
  // with the order (Restaurant::DeliveryCustomer). Once a customer is taken,
  // the name field is theirs to correct, not a search.
  function initCustomerLookup(form) {
    var host = form.querySelector('[data-rst-customer-lookup]');
    if (!host) return;
    var url = host.getAttribute('data-url');
    var status = host.querySelector('[data-rst-phone-status]');
    var phoneInput = form.querySelector('#rst-delivery-phone');
    var nameInput = form.querySelector('#rst-delivery-name');
    var address = form.querySelector('#rst-delivery-address');
    var select = form.querySelector('#rst-customer');
    var defaultCustomer = select ? select.value : '';
    var picked = null;
    var filledName = null;
    var filledAddress = null;
    var lookups = [];

    // 03001234567, +92 300 1234567 and 0092... are all 3001234567.
    var national = function (value) {
      return String(value || '').replace(/\D/g, '').replace(/^(0092|92|0)/, '');
    };
    var numbers = function (customer) {
      return String(customer.phone || '').split(',').filter(Boolean);
    };
    // A customer saved with no name is named by their phone: not a name.
    var realName = function (customer) {
      return /[^\d\s+()-]/.test(customer.name || '') ? customer.name : '';
    };

    function setStatus(icon, before, name) {
      if (!status) return;
      status.textContent = '';
      if (!icon) { status.hidden = true; return; }
      var i = document.createElement('i');
      i.className = 'fas ' + icon;
      i.setAttribute('aria-hidden', 'true');
      var span = document.createElement('span');
      span.appendChild(document.createTextNode(before));
      if (name) {
        var strong = document.createElement('strong');
        strong.textContent = name;
        span.appendChild(strong);
      }
      status.appendChild(i);
      status.appendChild(span);
      status.hidden = false;
    }

    function setCustomer(id, name) {
      if (!select) return;
      if (id && !select.querySelector('option[value="' + id + '"]')) {
        var option = document.createElement('option');
        option.value = id;
        option.textContent = name;
        select.appendChild(option);
      }
      if (select.value === String(id)) return;
      select.value = String(id);
      select.dispatchEvent(new Event('change', { bubbles: true }));
    }

    // chosen: picked from a list, so every field takes theirs; an exact
    // number typed out fills only the name and address left empty.
    function pick(customer, chosen) {
      if (!picked && select) defaultCustomer = select.value;
      picked = customer;
      if (phoneInput && chosen && numbers(customer).length) phoneInput.value = numbers(customer)[0];
      if (address && customer.address && (chosen || !address.value.trim())) {
        address.value = customer.address;
        filledAddress = customer.address;
      }
      var name = realName(customer);
      if (nameInput && name && (chosen || !nameInput.value.trim())) {
        nameInput.value = name;
        filledName = name;
      }
      setCustomer(customer.id, customer.name);
      setStatus('fa-user-check', 'Saved customer: ', customer.name);
      lookups.forEach(function (lookup) { lookup.close(); });
    }

    // The phone no longer the picked customer's: back to the cart's own
    // customer, and the name and address the match filled in (untouched
    // since) go too.
    function unpick() {
      picked = null;
      if (nameInput && filledName !== null && nameInput.value === filledName) nameInput.value = '';
      if (address && filledAddress !== null && address.value === filledAddress) address.value = '';
      filledName = null;
      filledAddress = null;
      setCustomer(defaultCustomer, '');
      setStatus(null);
    }

    function attach(kind, input) {
      var field = input && input.closest('[data-rst-lookup]');
      var list = field && field.querySelector('[data-rst-suggest]');
      if (!list) return null;
      var results = [];
      var active = -1;
      var timer = null;
      var request = null;

      function close() {
        list.hidden = true;
        list.textContent = '';
        input.setAttribute('aria-expanded', 'false');
        input.removeAttribute('aria-activedescendant');
        active = -1;
      }

      function highlight(index) {
        var items = list.querySelectorAll('[role="option"]');
        if (!items.length) return;
        active = (index + items.length) % items.length;
        items.forEach(function (item, i) {
          item.classList.toggle('is-active', i === active);
          item.setAttribute('aria-selected', i === active ? 'true' : 'false');
        });
        input.setAttribute('aria-activedescendant', items[active].id);
        items[active].scrollIntoView({ block: 'nearest' });
      }

      function render() {
        list.textContent = '';
        results.forEach(function (customer, index) {
          var item = document.createElement('li');
          item.id = 'rst-' + kind + '-option-' + index;
          item.className = 'rst-suggest-item';
          item.setAttribute('role', 'option');
          item.setAttribute('aria-selected', 'false');
          item.setAttribute('data-index', index);
          var name = document.createElement('span');
          name.className = 'rst-suggest-name';
          name.textContent = customer.name || customer.phone;
          var meta = document.createElement('span');
          meta.className = 'rst-suggest-meta';
          meta.textContent = [customer.phone || 'No phone saved', customer.address].filter(Boolean).join(' · ');
          item.appendChild(name);
          item.appendChild(meta);
          list.appendChild(item);
        });
        list.hidden = false;
        input.setAttribute('aria-expanded', 'true');
        active = -1;
      }

      var enough = function (typed) {
        return kind === 'phone' ? national(typed).length >= 3 : typed.trim().length >= 2;
      };

      function lookup() {
        var typed = input.value;
        if (!enough(typed)) {
          results = [];
          close();
          if (kind === 'phone' && !picked) setStatus(null);
          return;
        }
        if (request) request.abort();
        request = window.AbortController ? new AbortController() : null;
        fetch(url + '?' + kind + '=' + encodeURIComponent(typed), {
          headers: { Accept: 'application/json' }, credentials: 'same-origin',
          signal: request ? request.signal : undefined
        })
          .then(function (response) { return response.ok ? response.json() : []; })
          .then(function (found) {
            if (input.value !== typed) return;
            results = Array.isArray(found) ? found : [];
            var exact = results.filter(function (customer) { return customer.exact; });
            if (kind === 'phone' && exact.length === 1) {
              pick(exact[0], false);
            } else if (results.length) {
              render();
            } else {
              close();
              if (kind === 'phone' && !picked) {
                if (national(typed).length >= 7) setStatus('fa-user-plus', 'New customer: saved with this order');
                else setStatus(null);
              }
            }
          })
          .catch(function () { /* a superseded or failed lookup: keep typing */ });
      }

      input.addEventListener('input', function () {
        if (kind === 'name') {
          // A taken customer's name being corrected, not a new search.
          if (picked) { close(); return; }
        } else if (picked && numbers(picked).length &&
                   !numbers(picked).some(function (number) { return national(number) === national(input.value); })) {
          unpick();
        }
        clearTimeout(timer);
        timer = setTimeout(lookup, 200);
      });

      input.addEventListener('keydown', function (event) {
        if (list.hidden) return;
        if (event.key === 'ArrowDown') { event.preventDefault(); highlight(active + 1); }
        else if (event.key === 'ArrowUp') { event.preventDefault(); highlight(active - 1); }
        else if (event.key === 'Escape') { event.preventDefault(); close(); }
        else if (event.key === 'Enter' && active >= 0) { event.preventDefault(); pick(results[active], true); }
      });

      // mousedown keeps the focus in the field, so blur does not close the
      // list before the click lands.
      list.addEventListener('mousedown', function (event) { event.preventDefault(); });
      list.addEventListener('click', function (event) {
        var item = event.target.closest('[role="option"]');
        if (item) pick(results[Number(item.getAttribute('data-index'))], true);
      });
      input.addEventListener('blur', function () { setTimeout(close, 150); });

      return { close: close };
    }

    lookups = [attach('phone', phoneInput), attach('name', nameInput)].filter(Boolean);
  }

  // Takes parameters off the address without a reload, so a reload does not
  // repeat what they did (open the payment, print a ticket).
  function dropParams(names) {
    if (!window.history.replaceState) return;
    var url = new URL(window.location.href);
    names.forEach(function (name) { url.searchParams.delete(name); });
    window.history.replaceState(window.history.state, '', url.pathname + url.search + url.hash);
  }

  // ---- order screen: menu --------------------------------------------------------
  function initMenu(host) {
    var url = host.getAttribute('data-url');
    var search = document.querySelector('[data-rst-menu-search]');
    var buttons = document.querySelectorAll('[data-rst-category]');
    var category = '';
    var timer = null;
    var request = 0;

    function load() {
      var mine = ++request;
      var params = new URLSearchParams();
      if (category) params.set('category_id', category);
      if (search && search.value.trim()) params.set('q', search.value.trim());
      host.setAttribute('aria-busy', 'true');
      fetch(url + '?' + params.toString(), { headers: { Accept: 'text/html' }, credentials: 'same-origin' })
        .then(function (response) {
          if (!response.ok) throw new Error(response.status);
          return response.text();
        })
        .then(function (html) {
          if (mine !== request) return;
          host.innerHTML = html;
          document.dispatchEvent(new CustomEvent('rst:menu-loaded'));
        })
        .catch(function () {
          if (mine === request) host.innerHTML = '<p class="rst-empty">The menu could not be loaded. Try again.</p>';
        })
        .finally(function () { if (mine === request) host.removeAttribute('aria-busy'); });
    }

    buttons.forEach(function (button) {
      button.addEventListener('click', function () {
        buttons.forEach(function (b) { b.classList.toggle('is-active', b === button); });
        category = button.getAttribute('data-rst-category');
        load();
      });
    });
    if (search) {
      search.addEventListener('input', function () {
        clearTimeout(timer);
        timer = setTimeout(load, 250);
      });
    }
    load();
  }

  // ---- dialogs ---------------------------------------------------------------------
  function initDialogs() {
    document.addEventListener('click', function (event) {
      // A click on the dimmed backdrop lands on the <dialog> itself (its body
      // fills it edge to edge): close, as Esc does.
      if (event.target.matches && event.target.matches('dialog.rst-dialog[open]')) {
        event.target.close();
        return;
      }
      var opener = event.target.closest('[data-rst-open]');
      if (opener) {
        // From inside a dialog (New order -> Dine in, and Back): one replaces
        // the other rather than stacking on it.
        var from = opener.closest('dialog[open]');
        if (from) from.close();
        var dialog = document.getElementById(opener.getAttribute('data-rst-open'));
        if (dialog && dialog.showModal) {
          dialog.showModal();
          dialog.dispatchEvent(new CustomEvent('rst:opened'));
        }
        return;
      }
      var closer = event.target.closest('[data-rst-close]');
      if (closer) {
        closer.closest('dialog').close();
        return;
      }
      var voider = event.target.closest('[data-rst-void]');
      if (voider) {
        var voidDialog = document.getElementById('rst-void');
        var form = voidDialog.querySelector('[data-rst-void-form]');
        form.action = voider.getAttribute('data-rst-void');
        voidDialog.querySelector('[data-rst-void-name]').textContent = voider.getAttribute('data-rst-void-title');
        form.reset();
        voidDialog.showModal();
      }
    });
    // A merge needs saying yes to: it cannot be undone from here.
    document.addEventListener('submit', function (event) {
      var button = event.target.querySelector('[data-rst-confirm]');
      var question = button && button.getAttribute('data-rst-confirm');
      if (question && !window.confirm(question)) event.preventDefault();
    });
  }

  // ---- the slip's preview (orders/show #rst-slip) ----
  // The slip page loads into the frame each time the dialog opens, so it is
  // the order as it is now; Print prints the frame (its own paper size).
  // After the cart's Slip the order opens with ?slip=1 and the dialog open.
  function initSlip(dialog) {
    var frame = dialog.querySelector('[data-rst-slip-frame]');
    var print = dialog.querySelector('[data-rst-slip-print]');
    if (!frame || !print) return;

    frame.addEventListener('load', function () {
      if (frame.getAttribute('src')) print.disabled = false;
    });
    dialog.addEventListener('rst:opened', function () {
      print.disabled = true;
      var src = frame.getAttribute('data-src');
      frame.setAttribute('src', src + (src.indexOf('?') < 0 ? '?' : '&') + 't=' + Date.now());
    });
    print.addEventListener('click', function () {
      try {
        frame.contentWindow.focus();
        frame.contentWindow.print();
      } catch (error) {
        // A frame that cannot be reached: the slip's own page has Print.
        window.open(frame.getAttribute('data-src').replace(/[?&]preview=1/, ''), '_blank');
      }
    });

    if (dialog.hasAttribute('data-rst-autopen')) {
      dialog.showModal();
      dialog.dispatchEvent(new CustomEvent('rst:opened'));
      dropParams(['slip']);
    }
  }

  // ---- kitchen board ----------------------------------------------------------------
  function initBoard(host) {
    var url = host.getAttribute('data-url');
    var live = document.querySelector('[data-rst-live]');
    setInterval(function () {
      if (document.hidden) return;
      fetch(url, { headers: { Accept: 'text/html' }, credentials: 'same-origin' })
        .then(function (response) {
          if (!response.ok) throw new Error(response.status);
          return response.text();
        })
        .then(function (html) {
          host.innerHTML = html;
          tickTimers();
          if (live) { live.classList.remove('is-stale'); live.textContent = 'Updates every 10 seconds'; }
        })
        .catch(function () {
          if (live) { live.classList.add('is-stale'); live.textContent = 'Not updating — check the connection'; }
        });
    }, 10000);
  }

  function init() {
    if (document.querySelector('[data-rst-since]') || document.querySelector('[data-rst-board]')) {
      tickTimers();
      setInterval(tickTimers, 30000);
    }
    var cart = document.querySelector('[data-rst-cart]');
    if (cart) initCart(cart);
    var menu = document.querySelector('[data-rst-menu]');
    if (menu) initMenu(menu);
    if (document.querySelector('dialog.rst-dialog, [data-rst-confirm]')) initDialogs();
    var slip = document.querySelector('[data-rst-slip]');
    if (slip) initSlip(slip);
    // A ticket printing from its hidden frame: a reload would print it again.
    if (document.querySelector('[data-rst-print-frame]')) dropParams(['print_receipt', 'print_kot', 'tendered', 'kot']);
    var board = document.querySelector('[data-rst-board]');
    if (board) initBoard(board);
    // Reports' Print (the header button): the print stylesheet drops the app around it.
    if (document.querySelector('[data-rst-print]')) {
      document.addEventListener('click', function (event) {
        if (event.target.closest('[data-rst-print]')) window.print();
      });
    }
  }

  if (document.readyState === 'loading') document.addEventListener('DOMContentLoaded', init);
  else init();
})();
