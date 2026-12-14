# Common CRUDs across sys_types

Which CRUD modules are shared by the most system types, and which are one-off.

`PosSetting.sys_type` has 17 members
(`POS batamega batha industry MobileShop HousingScheme FastFood Draw CustomClear
Factory ColdStorage Dealer SaleMan Tower Taxi PhoneShop OilStation`), and a
tenant's whole menu is chosen from it.

---

## Read this first: the code no longer differentiates

Two facts that decide how much this ranking is worth.

**Every controller exists for every sys_type.**
[`config/initializers/dynamic_controllers.rb`](../config/initializers/dynamic_controllers.rb)
subclasses all ~55 `V2::Zerobase::*` controllers into all 17 module namespaces
unconditionally, and the `namespace :v2` block in
[`config/routes.rb`](../config/routes.rb) draws the same `resources` for each
namespace. So *every* CRUD listed below is routable under *every* sys_type. The
sidebar, not the router, is what decided real exposure.

**And the sidebar has already stopped differentiating.**
`app/views/layouts/shared/_v2_sidebar.html.erb` is shared by all 17 types and
gates entries with `check_is_hidden_by_module(...)` — a per-user
`UserPermission.is_hidden` lookup. The only hardcoded sys_type branch left in it
is the cold-storage report group. The per-type sidebars
(`_sidebar_dealer.html.erb`, `_sidebar_coldstorage.html.erb`, …) are no longer
rendered.

So this table records **intent** — what each vertical was built to expose —
not what any given tenant sees today. For live usage the source would be
`UserPermission` rows grouped by module, joined against each tenant's
`PosSetting.sys_type`.

---

## Universal — 16/16

Present in every per-sys_type sidebar. These are where shared UI and shared
partials pay off across the whole product.

### People & access
`users` · `sys_users` · `staffs` · `user_types` · `user_groups` · `departments`

### Catalog
`products` · `product_categories` · `product_sub_categories`

### Money
`accounts` · `payments` · `expenses` · `expense_types` · `expense_vouchers`
`salaries` · `salary_details` · `investments` · `loans`

### Lookup / infrastructure
`cities` · `countries` · `reports`

---

## Near-universal — 14–15/16

| CRUD | Coverage | Absent from |
|---|---|---|
| `item_types` | 15/16 | batamega |
| `keepr_accounts` | 15/16 | batamega |
| `keepr_journals` | 15/16 | batamega |
| `items` | 14/16 | Draw, batamega |
| `ledger_books` | 14/16 | Draw, industry |
| `staff_ledger_books` | 14/16 | batamega, industry |
| `purchase_sale_details` | 14/16 | ColdStorage, Draw |
| `staff_attendances` | 14/16 | Taxi, Tower |
| `bd_backups` | 14/16 | batamega, industry |
| `helps` | 14/16 | batamega, industry |
| `crm_summary` | 14/16 | PhoneShop, batamega |
| `purchase_summaries` | 14/16 | PhoneShop, batamega |
| `expense_summaries` | 14/16 | PhoneShop, batamega |
| `inventory_summary` | 14/16 | PhoneShop, batamega |

`batamega` and `industry` are the two consistently thinnest verticals; anything
missing from a near-universal row is usually one of them.

---

## Majority — 9–13/16

| CRUD | Coverage | Absent from |
|---|---|---|
| `sales` | 13/16 | HousingScheme, PhoneShop, batamega |
| `orders` | 13/16 | ColdStorage, Draw, batamega |
| `daily_sales` | 13/16 | ColdStorage, Draw, batha |
| `product_stocks` | 11/16 | Dealer, Draw, HousingScheme, Tower, batamega |
| `production_block_types` | 11/16 | Dealer, HousingScheme, Tower, batamega, industry |
| `productions` | 10/16 | Dealer, Draw, HousingScheme, Tower, batamega, batha |
| `sale_closes` | 10/16 | ColdStorage, CustomClear, Draw, FastFood, batamega, industry |
| `sms` | 10/16 | CustomClear, Draw, Factory, FastFood, batamega, industry |
| `product_warranties` | 9/16 | Dealer, Draw, HousingScheme, Tower, batamega, batha, industry |
| `profit_reports` | 9/16 | CustomClear, Draw, Factory, FastFood, batamega, batha, industry |

The split here is real product shape, not neglect: `productions` /
`production_block_types` are manufacturing, and the verticals missing them
(Dealer, HousingScheme, Tower) don't manufacture anything.

---

## Minority — 3–8/16

| CRUD | Coverage | Present in |
|---|---|---|
| `crms` (legacy) | 7/16 | batamega, CustomClear, Dealer, Factory, FastFood, PhoneShop, SaleMan |
| `pdf_templates` | 6/16 | batha, ColdStorage, OilStation, PhoneShop, SaleMan, Taxi |
| `pdf_template_elements` | 6/16 | same as above |
| `csv_templates` | 6/16 | same as above |
| `account_types` | 4/16 | OilStation, PhoneShop, SaleMan, Taxi |
| `follow_ups` | 4/16 | CustomClear, Dealer, FastFood, SaleMan |
| `team_members` | 4/16 | CustomClear, Dealer, FastFood, SaleMan |
| `compaigns` | 4/16 | Dealer, FastFood, HousingScheme, Tower |
| `sale_returns` | 4/16 | Factory, MobileShop, OilStation, PhoneShop |
| `order_sales` | 4/16 | MobileShop, PhoneShop, SaleMan, Taxi |
| `sale_deals` / `staff_deals` | 3/16 | Dealer, HousingScheme, Tower |

---

## One or two sys_types only

Vertical-specific, and correctly so.

- **CRM settings** — `deal_types`, `task_types`, `lead_statuses`, `lead_sources`,
  `lead_projects`, `client_statuses`: **batamega + Dealer** only.
  `pools` and `leads` narrower still.
- **Cold storage** — `cold_storage_inwards`, `cold_storage_outwards`,
  `order_inwards`, `order_outwards`, `arti_bill_*`, `stock_report_*`,
  `combine_ledger_books`, `pending_bills_ledger_books`.
- **Housing scheme** — `projects`, `project_investments`, `project_expenses`,
  `plot_mappings`, `markers`, `map_images`, `property_plans`,
  `installment_summary`.
- **Factory / industry** — `raw_products`, `daily_books`,
  `production_report_daily_books`, `gates`, `pather_salary_details`.
- **Taxi** — `staff_taxi_attendances`.
- **Mobile / phone shop** — `serial_numbers`, `product_stock_exchanges`,
  `purchase_details`.

---

## Where this came from

Parsed the 16 per-sys_type sidebars that map 1:1 to a `sys_type` enum member,
extracting every `*_path` route helper and normalising the namespaced forms so
one CRUD counts once:

```
pos_products_path
dealer_products_path      →  products
coldstorage_products_path
v2_#{sys}_products_path
```

Action prefixes (`new_`, `edit_`, `customer_`, `supplier_`, `own_`, `biller_`,
`auto_print_`, `show_`, `unassigned_leads_`, `list_for_`) are stripped too, so
`new_pos_purchase_sale_detail_path` folds into `purchase_sale_details`.

Excluded from the counts: `dashboard`, `settings`, and the `reports_*` pages —
report screens, not CRUD modules.

Two sidebar files are **not** counted because they have no `sys_type` enum
member: `_sidebar_abom.html.erb` and `_sidebar_camera_shop.html.erb`. The `POS`
member also has no dedicated file — the POS route helpers
(`pos_purchase_sale_details_path`, `customer_pos_sys_users_path`) appear inside
`_sidebar_oil_station.html.erb`, so POS is represented by that file rather than
counted separately. Hence 16 sidebars for 17 members.
