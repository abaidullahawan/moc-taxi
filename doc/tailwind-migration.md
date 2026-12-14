# Tailwind migration — JS-bound class reference

Generated during migration setup. **Read this before converting any view.**

## Why this exists

Class names in this app are not purely presentational. jQuery selectors,
delegated handlers and DOM traversal bind to them, and a lot of that code
computes money: invoice totals, GST, discounts, stock levels.

Renaming or removing one of these classes during a Tailwind conversion does
not produce a visible error. The page renders, the handler never fires, and
the total silently computes wrong. On live tenant data.

**Rule: the classes listed here stay on the element. Add Tailwind utilities
alongside them; never replace them.**

```erb
<%# WRONG - handler no longer matches %>
<input class="w-24 rounded border px-2 py-1">

<%# RIGHT - hook preserved, styling added %>
<input class="cost-price w-24 rounded border px-2 py-1">
```

## Files

| File | Contents |
|---|---|
| `DO-NOT-TOUCH-classes.txt` | All 346 JS-bound classes, incl. framework names |
| `app-bound-classes.txt` | The 299 app-specific ones — the list that matters |
| `js-classes-jquery.txt` | `$('.foo')` in `app/assets/javascripts` |
| `js-classes-views.txt` | `$('.foo')` in inline `<script>` blocks in views |
| `js-classes-delegated.txt` | `.on('click', '.foo')` delegated handlers |
| `js-classes-traversal.txt` | `.closest('.foo')`, `.find('.foo')`, etc. |
| `js-classes-dom.txt` | `querySelector`, `getElementsByClassName`, `classList` |

## Highest-risk classes

These drive billing math. Treat any view containing them as requiring
manual verification in the running app after conversion — not just a
visual check, but entering values and confirming totals.

| Class | Views | Role |
|---|---|---|
| `stock` | 162 | Stock levels / availability |
| `quantity-price` | 87 | Line quantity x price |
| `cost-price` | 77 | Purchase cost input |
| `total-cost-price` | 75 | Line total |
| `discount-price` | 72 | Discount amount |
| `purchase_sale_detail_total_bill` | 33 | Invoice grand total |
| `gst-total` | 8 | GST calculation |
| `sale-price` | 6 | Sale price input |

Also high-risk, same rule: `expense_total_bill`,
`expense_voucher_total_bill`, `salary_detail_amount`,
`purchase_sale_discount_amount`, `sale_other_payments_total_display`,
`outward-stock-value`, `product-stock`, `raw-quantity`, `wage-rate`.

## Beyond class names

Class hooks are not the only coupling. Also preserve:

- **`data-*` attributes** — Bootstrap JS reads `data-toggle` (416 views),
  `data-bs-toggle` (293), `data-target`, `data-bs-target`. Modals (297
  views), collapse (289) and tooltips (296) all depend on these plus
  Bootstrap's own classes.
- **Element `id`s** — many handlers bind by id rather than class.
- **`name` attributes** — Rails form params. Changing one silently drops
  the field from `params`.
- **`link_to_add_association`** — Cocoon; depends on markup structure for
  nested `follow_ups` and line items.

## Regenerating

The extraction commands are in the migration setup transcript. Re-run them
after any significant JS change so this list stays accurate.
