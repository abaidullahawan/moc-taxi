# Design system

How screens in this app are built, so that a new one looks like the ones next to it.

This is a description of what the code already does, not a proposal. Every token,
class and partial below exists today. The authorities are:

| What | Where |
|---|---|
| Colour / type / shadow tokens | `app/assets/tailwind/dashboard.tailwind.css` (`@theme` block) |
| Component CSS (409 classes) | `app/assets/tailwind/shared/crm_components.css` |
| Component behaviour (no jQuery) | `app/assets/dashboard/crm_scaffold.js` |
| Reusable markup | `app/views/v2/zerobase/shared/_crm_*.html.erb` |
| Which pages get which shell | `ApplicationController` (`TAILWIND_*` constants) |

If this document and the code disagree, the code is right — fix the document.

---

## 1. The two shells

The app runs **two page shells at once**. This is the single most important thing
to understand before styling anything.

**Tailwind shell** — `tailwind_shell?` returns true. The `<head>` loads
`dashboard.tailwind.css` + `crm_scaffold.js` and **no Bootstrap, no jQuery, no
select2, no Alpine, no bootstrap-table.**

**Bootstrap shell** — everything else. The legacy `application.css` / `application.js`
with all of the above.

```
tailwind_shell?
├── dashboard#index          → unless the tenant is in SPECIALISED_DASHBOARD_SYS_TYPES
├── TAILWIND_PAGES           → explicit "controller_path => [actions]" pairs
└── TAILWIND_CRM_ACTIONS     → index, unassigned_leads, new, edit, show, transfer
    on a controller in TAILWIND_CRM_BASE_CONTROLLERS
    AND not in TAILWIND_CRM_EXCLUDED_ACTIONS
    AND tailwind_crm_template?   ← asks the resolver which file actually wins
```

### The rule that catches everyone

Subclassing a converted controller is **not** enough to get the Tailwind shell.
Many tenant types ship their own copy of a module's views — `app/views/taxi/ledger_books/`,
`app/views/coldstorage/ledger_books/`, `app/views/tower/products/`, about a dozen
more — and Rails' `_prefixes` puts the tenant copy *ahead* of the `v2/zerobase` one.

`tailwind_crm_template?` therefore asks the resolver which template is really about
to render and only returns true if it lives under `app/views/v2/zerobase/`. Without
that check those tenants would get the Tailwind `<head>` wrapped around Bootstrap
markup: no jQuery, no select2, dead dropdowns and tables.

**So before converting a module, grep for tenant overrides:**

```bash
find app/views -path '*/<module_name>/*' -not -path 'app/views/v2/*'
```

Each hit is a separate screen that keeps the old shell until it is also converted.
This is by design and needs no list to maintain — convert a tenant's copy and it
moves on its own.

### Writing CSS that survives both shells

`application.css` ships **unlayered** rules for `h1`, `.btn`, `button`, `.card`,
`.rounded-*` and `body { font-family: Poppins }`. Tailwind utilities live in
`@layer utilities`, and **an unlayered rule beats any layered one regardless of
specificity.**

Consequences:

- A Tailwind utility (`rounded-full`, `font-bold`, `px-3`) may silently lose on the
  Bootstrap shell. Where shared markup renders on both shells — the navbar is the
  example — the classes are restated as **owned, unlayered rules** in both
  `dashboard.tailwind.css` and `application.tailwind.css`. Those two blocks must
  stay in sync.
- Every `crm-*` rule is scoped under `.crm-page` so it can never leak onto a
  non-CRM Bootstrap page.
- `.crm-page` itself restates `font-family: Inter` and cancels the `.container-fluid`
  gutter. On the Tailwind shell that is a no-op; on the Bootstrap shell (only
  `leads#show`) it is what makes the odd page out match the list it was reached from.

---

## 2. Tokens

Defined once in the `@theme` block. **Use the token, never the hex.**

### Colour

| Token | Value | Use for |
|---|---|---|
| `--color-ink` | `#0f1d59` | Headings, strong cell text, primary emphasis |
| `--color-ink-soft` | `#3d4a7a` | Code chips, secondary headings |
| `--color-text` | `#1e293b` | Body and table cell text |
| `--color-muted` | `#64748b` | Labels, breadcrumbs, column headers, captions |
| `--color-faint` | `#94a3b8` | Separators, disabled glyphs, crumb chevrons |
| `--color-accent` | `#2563eb` | Primary buttons, links, active tab, focus ring |
| `--color-accent-soft` | `#eff4ff` | Header icon badge, info pill background |
| `--color-accent-400` | `#4f83f7` | Focus border |
| `--color-success` / `-soft` | `#059669` / `#ecfdf5` | Positive pill, credit |
| `--color-danger` / `-soft` | `#dc2626` / `#fef2f2` | Destructive action, error, debit |
| `--color-warning` / `-soft` | `#d97706` / `#fffbeb` | Caution pill |
| `--color-canvas` | `#f5f7fb` | Page ground, table header, row hover, code chip |
| `--color-card` | `#ffffff` | Panel, card and input backgrounds |
| `--color-line` | `#e6eaf2` | Standard borders, row rules |
| `--color-line-strong` | `#d7dded` | Input borders, ghost button borders |

Soft variants are backgrounds; the base is the matching foreground. A pill is
always `background: X-soft; color: X`.

### Type

`--font-sans: Inter, -apple-system, BlinkMacSystemFont, "Segoe UI", Roboto, sans-serif`

| Role | Size | Weight | Extra |
|---|---|---|---|
| Page title | `1.5rem` | 700 | `letter-spacing: -0.01em` |
| Card / section title | `0.78rem` | 700 | uppercase, `0.06em` |
| **Field label, table header** | `0.72rem` | 700 | uppercase, `0.04em`, muted |
| Body, table cell, input | `0.85rem` | 400 | |
| Button | `0.85rem` | 600 | |
| Breadcrumb, caption | `0.8rem` | 400 | muted |
| Pill / chip | `0.72rem` | 700 | |

Numeric columns use `.dash-nums` (`font-variant-numeric: tabular-nums`) so digits
align down a column.

Urdu content carries `.urdu-font` — the record's display name in tables, detail
rows and the name field on forms.

### Shape, depth, motion

- **Radius** — `14px` panels & cards · `12px` header icon badge · `9px` buttons,
  inputs, selects · `5px` code chip · `999px` pills
- **Shadow** — `--shadow-card` for resting surfaces, `--shadow-lift` for overlays
  (menus, dialogs, pickers). Tables and panels are separated by borders, not shadow.
- **Motion** — `.15s` on colour transitions; `.25s` on a row fading out after
  delete. `--animate-rise` / `.rise-in` for entrance, staggered via `--d`.
  Nothing else animates.

### Spacing

Multiples of `0.1rem`, most commonly `0.4 / 0.6 / 0.9 / 1.1 / 1.25rem`.
Table cells `0.7rem 0.85rem`; header cells `0.65rem 0.85rem`; buttons
`0.55rem 1rem` (`--sm`: `0.42rem 0.75rem`).

---

## 3. Page anatomy

Every converted screen is one of three shapes. Both index and record screens open
with `.crm-page`, which scopes all component CSS.

### Index

```erb
<div class="crm-page crm-index-page">
  <p id="crm-flash" class="crm-flash" hidden role="status"></p>

  <%= render "v2/zerobase/shared/crm_page_header", icon:, title:, crumb:,
        new_path:, new_label: %>

  <div class="crm-panel" data-crm-tabs data-active-tab="records">
    <%= render "v2/zerobase/shared/crm_tabs", active:, tabs: [...] %>

    <section data-crm-pane="records" role="tabpanel">
      <%= render "v2/zerobase/shared/crm_filter_bar", ... %>
      <%= render "v2/zerobase/shared/crm_settings_table", ... %>
    </section>
    <%# one <section data-crm-pane> per tab, all but the active one `hidden` %>
  </div>

  <%= render partial: "/v2/zerobase/shared/download_files" %>
</div>
```

The standard settings index has eight tabs: **All records · Archived · Reports ·
Analytics · Import/Export · Logs · Templates · Related links.** Analytics and Logs
load on first open via `data-crm-lazy`.

### Record (show)

`crm_record_header` (icon, title, `#id` badge, crumbs, actions) then `.crm-cols` →
two `.crm-col`: detail card on the left, `crm_activity_log` on the right.

### Form (new / edit)

`crm_record_header` with a "Back to list" ghost action, then one `.crm-card` whose
body is the module's `partials/_form`.

---

## 4. Components

### Buttons

| Class | Use |
|---|---|
| `.crm-btn.crm-btn--primary` | The one affirmative action on the screen |
| `.crm-btn.crm-btn--ghost` | Everything secondary — Back, Export, Cancel |
| `.crm-btn.crm-btn--danger-ghost` | Destructive |
| `+ .crm-btn--sm` | Inside toolbars, tabs and cards |

One primary button per screen. Row-level actions live in the `crm_row_menu`, not
as inline buttons.

### Tables

`crm_settings_table` handles the common shape and is configurable rather than
forked. Its locals:

| Local | Default | Purpose |
|---|---|---|
| `collection`, `search` | — | Rows and the Ransack object for sort links |
| `name_attr` | `:title` | The display attribute (`name`, `caller_name`, …) |
| `title_label` | `"Title"` | Header for that column |
| `show_code` | `true` | Some models have no code, or never use it |
| `show_comment` | `true` | Some models have no comment column |
| `name_partial` | — | Render the name cell from a partial, for a name that is a link or lives on an association (`product_stocks` is named by its product) |
| `extra_cols` | `[]` | `{ label:, attr:, sort:, partial:, locals:, numeric: }` |
| `archived` | `false` | Restore / permanent-delete row menu |

`attr` prints a value; `partial` renders a cell partial with a `record` local, for
anything that is a link, a pill or a computed count. `locals` adds further locals
to that partial, so one file can serve several columns that differ only by which
attribute they read (`product_stocks` has five decimal columns like this). Give a
computed cell no `sort`.

Fixed widths: `.crm-col-check` 42px · `.crm-col-id` 74px · `.crm-col-action` 56px.
Wrap in `.crm-table-wrap` (`overflow-x: auto`) — **the page body must never scroll
horizontally.**

### Forms

`.crm-form-grid` is a responsive grid: 1 column, 2 at `700px`, 3 at `1180px`.
`.crm-form-full` spans the row — use it for textareas and JSON blobs.

Booleans go **below** the grid in a `.crm-form-section` as `.crm-toggle--chip`
checkboxes: a checkbox sitting in a column of text inputs lines up with nothing.

Always emit the companion hidden `"0"` field with a checkbox, or clearing the box
sends no param and the flag can never be turned off.

`crm_settings_form` takes `name_attr`, `title_label`, `show_comment`, `show_code`,
`code_required`, `autofill_code`, `code_prefix`, `toggles`, `extra_fields` and
`i18n_segment`. `crm_settings_detail` additionally takes `name_value`
(pre-rendered html for the name row), and `crm_filter_bar` takes `option_label`
(what to read for the filter's option labels when `name_attr` is a Ransack key
spanning an association).
Prefer passing a local over writing a new form.

### Pills

`.crm-pill` + `--ok` `--info` `--warn` `--danger` `--urgent` `--off` `--muted`
`--success` `--warning`. Map a domain enum onto one of these; do **not** invent
per-value classes.

### Empty states

Always `crm_empty` — icon, title, subtitle, and a create action where the user has
permission. Distinguish "nothing here yet" from "nothing matches that filter"
(`.crm-nofilter`).

### Everything else

`crm_page_header` · `crm_record_header` · `crm_tabs` · `crm_toolbar` ·
`crm_filter_bar` · `crm_pagination` · `crm_row_menu` · `crm_checkbox` ·
`crm_stat_tiles` · `crm_collapse_card` · `crm_activity_log` · `crm_settings_detail`
(`.crm-kv` key/value rows) · `crm_import_export` · `crm_reports_tab` ·
`crm_templates_tab` · `crm_related_links` · `crm_date_range` · `crm_upload_field` ·
`crm_gallery_field` · `crm_pre` (JSON blobs).

---

## 5. Behaviour without jQuery

`crm_scaffold.js` replaces the four plugins the Tailwind shell does not load. It
is **swept, not opted into** — `initAll` re-runs over any markup that arrives after
page load, and every initialiser guards on a per-element flag so a re-scan cannot
double-bind.

| Was | Now |
|---|---|
| Alpine `x-data` / `x-show` tabs | `data-crm-tabs` + `data-crm-pane` |
| Chosen multi-select | `data-crm-multi` |
| select2 single select | Every `<select>` on a `.crm-page` |
| bootstrap-table search/sort | `data-crm-table` + server-side Ransack sort links |
| Bootstrap dropdown | Native `<details class="crm-row-menu">` |
| Bootstrap modal | Native `<dialog>` |
| jQuery daterangepicker | `data-crm-range` |
| `remote: true` (rails-ujs) | `data-crm-lazy` (once) / `data-crm-remote` (repeatable) |
| `data-confirm-modal` | `data-crm-confirm` dialog |

### Rules

- **Never add a `<script>` block to a converted view.** If behaviour is needed, add
  a swept initialiser to `crm_scaffold.js` and drive it from a `data-crm-*`
  attribute.
- **A `.js.erb` response must be plain DOM code**, not jQuery — those responses are
  fetched and `eval`'d on both shells. `_crm_row_action.js.erb` is the model: it
  replaced 39 byte-identical jQuery files.
- **Use `el.hidden`**, not `style.display`.
- Overlay widgets (date picker, custom select) **leave the original control in the
  DOM** holding the value. It stays the only thing that posts.

---

## 6. Adding a screen

1. **Check for tenant overrides** (§1). Each is a separate screen.
2. **Reuse a shared partial.** Most settings modules are a one-line
   `render "v2/zerobase/shared/crm_settings_index", icon: "fa-…"`. If the model's
   columns differ, pass `name_attr` / `title_label` / `show_comment` / `search_attr`
   / `extra_cols` — do not fork the partial.
3. **Wrap in `.crm-page`.** Nothing styles without it.
4. **Add the controller to `TAILWIND_CRM_BASE_CONTROLLERS`**, or the new markup
   renders unstyled against the Bootstrap shell.
5. **Check the Ransack predicate.** The filter bar defaults to
   `<name_attr>_or_comment_or_id_cont`. If the model has no `comment`, or overrides
   `ransackable_attributes` with an explicit list, pass `search_attr` — otherwise
   the page raises on load.
6. **Check for `.code`.** Option labels and table cells assume it. Models without
   one need `show_code: false`.
7. **Check the model inherits `ApplicationRecord`.** That is what restores
   Ransack's permit-everything default. `KeeprAccount` and `KeeprJournal`
   descend from gem classes instead, so every sort link and search on their
   indexes raised `RuntimeError` until an explicit `ransackable_attributes` was
   added.
8. **Delete the jQuery.** Converted forms frequently carry select2 blocks bound to
   elements that form never rendered.
9. **Render it.** Boot Rails and render index/new/edit/show against real rows
   before calling it done — ERB parsing proves nothing about missing methods or
   routes. Check the route's real `controller:` first — most v2 modules resolve
   to `v2/<tenant>/…`, but a few (`profit_reports`) pin an absolute
   `v2/zerobase/…`.

### Conversion checklist

- [ ] Tenant overrides found and accounted for
- [ ] `index` / `new` / `edit` / `show` render with real data
- [ ] `partials/_index_reports`, `_index_templates`, `_related_links`,
      `_index_import_export` each collapsed to the shared tab
- [ ] Controller listed in `TAILWIND_CRM_BASE_CONTROLLERS`
- [ ] No `<script>` in any view; no jQuery in any `.js.erb`
- [ ] `required` flags, routes and submit labels unchanged from the original
- [ ] Previously-converted modules still render (regression pass)

---

## 7. Accessibility and responsiveness

- Tabs: `role="tabpanel"`, `data-crm-tab` buttons, inactive panes `hidden`.
- Icon-only controls need `aria-label`; decorative icons `aria-hidden="true"`.
- Flash target `#crm-flash` is `role="status"`.
- Focus is always visible: `border-color: --color-accent-400` plus a
  `0 0 0 3px rgba(37,99,235,.12)` ring. Never remove it without a replacement.
- Hit targets ≥ 40px (`min-height: 40px` on inputs).
- Never rely on colour alone — pills carry text, sort links carry direction.
- Breakpoints: `700px` (form grid → 2 col), `1180px` (→ 3 col). Tables scroll
  inside `.crm-table-wrap` rather than widening the page.

---

## 8. Known exceptions

| Screen | Why |
|---|---|
| `leads#show` | Two status selects, the completion checkbox and the follow-up / note composers all run on jQuery + rails-ujs. Moving it would trade a cosmetic mismatch for four broken interactions. It is on the `crm_*` components and picks up the index's font and gutter through the "Shell parity" rules instead — so it matches, it just gets there via CSS. |
| Specialised dashboards | Tenant types in `SPECIALISED_DASHBOARD_SYS_TYPES` have their own partial tree. Only `dashboard/pos/index` is built and verified against the Tailwind shell. |
| Legacy `_index_search`, `_index_archived`, `_model_object`, `_search_filters` | Left in place, unreferenced, in every converted module. Removing them is one cleanup across all modules, not a piecemeal edit. |

When adding an exception, record **why** here. An undocumented exception reads as
a bug and gets "fixed" into a broken page.
