module V2::Zerobase::ExpenseTypesHelper
  # Tree view of the expense-type hierarchy, drawn with the crm tree
  # components (see the "Expense tree" block in crm_components.css).
  #
  # It used to be Bootstrap utilities toggled by a jQuery slideToggle handler in
  # the index template. Neither loads on the Tailwind shell, so the tree arrived
  # unindented and would not open or close. Each node with children is now a
  # native <details>, which needs no JS at all and keeps keyboard support.
  # Drawn on the same redesigned components as the voucher tree
  # (V2::Zerobase::ExpenseVouchersHelper), so the three Tree view tabs in this
  # module — expense types, expense bills and vouchers — read as one screen
  # rather than three generations of markup:
  #
  #   * aligned Debit / Credit / Balance columns under headings, instead of a
  #     run-on "D: 0.00 · C: 0.00 · Bal: 0.00" string that drifted right as the
  #     labels got longer
  #   * a toolbar with Expand all / Collapse all and a "Show empty types" toggle
  #   * empty branches hidden by default — this hierarchy is mostly unused, so
  #     the few types carrying money were lost among a dozen zero rows
  #   * a folder icon and a child count on a branch, so a parent reads as a
  #     grouping rather than as another leaf
  #   * zero figures dimmed, balances coloured by side
  #
  # The old synthetic root (an OpenStruct titled "Expense" wrapping the real
  # roots) is gone: it duplicated the "Expense" type that already exists at the
  # top level, so the tree opened with two identical rows nested in each other.
  # The toolbar's caption carries the same overall total that row was for.
  def expense_main_tree(root_title, expense_types, expense_type_totals, show_empty: false)
    totals = expense_type_totals || {}
    # .roots / root? also take a type that is its own parent (see ExpenseType.roots).
    roots  = expense_types.respond_to?(:where) ? expense_types.roots
                                              : Array(expense_types).select(&:root?)
    roots = roots.to_a

    visible = show_empty ? roots : roots.select { |t| expense_type_branch_live?(t, totals) }
    return expense_type_tree_blank if visible.blank?

    grand = roots.each_with_object({ debit: 0.0, credit: 0.0 }) do |type, acc|
      row = totals[type.id] || {}
      acc[:debit]  += row[:debit].to_f
      acc[:credit] += row[:credit].to_f
    end

    # The bar each row is drawn against: the largest turnover anywhere in the
    # tree, so the widest bar is full and every other reads against it.
    peak = totals.values.map { |r| r[:debit].to_f.abs + r[:credit].to_f.abs }.max.to_f

    grand_balance = roots.sum { |type| totals_for(type, totals, type.id)[:balance].to_f }

    content_tag(:div, class: "crm-tree", data: { crm_tree: true }) do
      safe_join([
        expense_type_tree_toolbar(root_title, grand, show_empty),
        crm_tree_grid(
          expense_tree_columns_head,
          content_tag(:ul, class: "crm-tree-root") do
            safe_join(
              visible.sort_by { |t| t.title.to_s.downcase }
                     .map { |t| expense_type_tree(t, totals, t.id, show_empty: show_empty, peak: peak) }
            )
          end,
          crm_tree_foot(crm_tree_columns(grand[:debit], grand[:credit], grand_balance))
        )
      ])
    end
  end

  # The bordered table the head, rows and totals sit in — a framed tree-grid
  # rather than rows floating on the panel.
  def crm_tree_grid(*parts)
    content_tag(:div, safe_join(parts.compact), class: "crm-tree-grid", role: "tree")
  end

  # The totals line under the tree, on the same columns as the rows.
  def crm_tree_foot(figures, label: "Total")
    content_tag(:div, class: "crm-tree-row crm-tree-foot") do
      safe_join([
        content_tag(:span, class: "crm-tree-label") { content_tag(:span, label, class: "crm-tree-name") },
        content_tag(:span, figures, class: "crm-tree-figs"),
        content_tag(:span, "", class: "crm-tree-jump-slot", aria: { hidden: true })
      ])
    end
  end

  def expense_type_tree(expense_type, totals, key, show_empty: false, peak: 0.0)
    node    = totals_for(expense_type, totals, key)
    figures = crm_tree_columns(node[:debit], node[:credit], node[:balance])

    children = Array(expense_type.children)
    children = children.select { |c| expense_type_branch_live?(c, totals) } unless show_empty

    turnover = node[:debit].to_f.abs + node[:credit].to_f.abs
    share    = peak.to_f.positive? ? (turnover / peak * 100) : 0
    zero     = node[:debit].to_f.zero? && node[:credit].to_f.zero?

    # Every row is a way into the records behind it. Without this the tree
    # states a figure and stops: you could see a type carried 539,158.00 and
    # had no way from here to the entries that make it up.
    href = expense_type_drill_path(expense_type)

    content_tag(:li, class: "crm-tree-node") do
      if children.blank?
        crm_tree_row(expense_type.title, figures, flat: true, icon: "fa-folder",
                     muted: zero, share: share, href: href,
                     href_title: "View #{expense_type.title} entries")
      else
        content_tag(:details, open: true, class: "crm-tree-branch") do
          safe_join([
            crm_tree_row(expense_type.title, figures, summary: true, icon: "fa-folder",
                         count: expense_type_descendant_count(expense_type),
                         share: share, href: href,
                         href_title: "View #{expense_type.title} entries"),
            content_tag(:ul, class: "crm-tree-sub") do
              safe_join(
                children.sort_by { |c| c.title.to_s.downcase }
                        .map { |c| expense_type_tree(c, totals, c.id, show_empty: show_empty, peak: peak) }
              )
            end
          ])
        end
      end
    end
  end

  # The expense-entries list, filtered to this type — the same Ransack key its
  # own filter bar posts, so the destination arrives already scoped.
  def expense_type_drill_path(expense_type)
    return nil if expense_type.id.blank?

    expense_entries_path("q[expense_type_id_in][]": expense_type.id)
  rescue StandardError
    nil
  end

  # True when this type, or anything beneath it, carries a figure — what lets
  # the default view drop the branches that are all zeroes.
  def expense_type_branch_live?(expense_type, totals)
    row = totals[expense_type.id]
    return true if row && (row[:debit].to_f.nonzero? || row[:credit].to_f.nonzero?)

    Array(expense_type.children).any? { |c| expense_type_branch_live?(c, totals) }
  end

  def expense_type_descendant_count(expense_type)
    Array(expense_type.children).sum { |c| 1 + expense_type_descendant_count(c) }
  end

  def expense_type_tree_toolbar(root_title, grand, show_empty)
    content_tag(:div, class: "crm-tree-toolbar") do
      safe_join([
        content_tag(:p, class: "crm-tree-caption") do
          safe_join([
            "#{root_title} — debit ",
            content_tag(:b, expense_amount(grand[:debit])),
            ", credit ",
            content_tag(:b, expense_amount(grand[:credit]))
          ])
        end,
        content_tag(:div, class: "crm-tree-tools") do
          safe_join([
            expense_tree_search_box,
            button_tag(type: "button", class: "crm-btn crm-btn--ghost crm-btn--sm",
                       data: { crm_tree_action: "expand" }) do
              safe_join([tag.i(nil, class: "fas fa-angles-down", aria: { hidden: true }), "Expand all"])
            end,
            button_tag(type: "button", class: "crm-btn crm-btn--ghost crm-btn--sm",
                       data: { crm_tree_action: "collapse" }) do
              safe_join([tag.i(nil, class: "fas fa-angles-up", aria: { hidden: true }), "Collapse all"])
            end,
            link_to(url_for(request.query_parameters.merge(
                      tab: "tree", show_empty: (show_empty ? nil : "1")
                    ).compact),
                    class: "crm-btn crm-btn--ghost crm-btn--sm#{' is-on' if show_empty}") do
              safe_join([
                tag.i(nil, class: "fas #{show_empty ? 'fa-eye-slash' : 'fa-eye'}", aria: { hidden: true }),
                show_empty ? "Hide empty types" : "Show empty types"
              ])
            end
          ])
        end
      ])
    end
  end

  # Filter-as-you-type over the rendered tree. Client-side on purpose: the whole
  # hierarchy is already on the page, so finding a type should not cost a round
  # trip, and a branch whose descendant matches stays open so the match is
  # visible rather than hidden inside a collapsed parent.
  def expense_tree_search_box
    content_tag(:span, class: "crm-tree-search") do
      safe_join([
        tag.i(nil, class: "fas fa-magnifying-glass", aria: { hidden: true }),
        tag.input(type: "search", class: "crm-tree-search-input",
                  placeholder: "Filter types…", autocomplete: "off",
                  "aria-label": "Filter expense types",
                  data: { crm_tree_filter: true })
      ])
    end
  end

  # The column captions over the figures. Shared with the voucher tree so the
  # two line up on the same track widths.
  def expense_tree_columns_head(name_label = "Expense type")
    content_tag(:div, class: "crm-tree-head", aria: { hidden: true }) do
      safe_join([
        content_tag(:span, name_label, class: "crm-tree-head-name"),
        content_tag(:span, "Debit",   class: "crm-tree-head-fig"),
        content_tag(:span, "Credit",  class: "crm-tree-head-fig"),
        content_tag(:span, "Balance", class: "crm-tree-head-fig crm-tree-head-fig--bal"),
        # Stands in for the rows' drill-through arrow, so the captions end where
        # the figures do instead of one arrow-width to their right.
        content_tag(:span, "", class: "crm-tree-jump-slot")
      ])
    end
  end

  def expense_type_tree_blank
    content_tag(:p, class: "crm-tree-blank") do
      safe_join([
        tag.i(nil, class: "fas fa-sitemap", aria: { hidden: true }),
        content_tag(:span, "Nothing has been booked against any expense type yet.")
      ])
    end
  end

  # Debit / credit / balance as three fixed columns. Balance is passed in here
  # (the types hierarchy carries its own running figure) rather than derived,
  # which is the one difference from the voucher tree's version.
  def crm_tree_columns(debit, credit, balance = nil)
    debit_f  = debit.to_f
    credit_f = credit.to_f
    bal      = balance.nil? ? (credit_f - debit_f) : balance.to_f

    # Balance is credit minus debit, shown the way a ledger prints it: the
    # amount, then which side it falls on. A bare red figure read as an error
    # on an expense tree, where a debit balance is the normal state.
    side = if bal.positive? then "Cr" elsif bal.negative? then "Dr" else "" end

    safe_join([
      content_tag(:span, expense_amount(debit_f),
                  class: "crm-tree-fig#{' is-zero' if debit_f.zero?}"),
      content_tag(:span, expense_amount(credit_f),
                  class: "crm-tree-fig#{' is-zero' if credit_f.zero?}"),
      content_tag(:span, class: "crm-tree-fig crm-tree-fig--bal#{expense_tree_bal_class(bal)}") do
        safe_join([expense_amount(bal.abs), content_tag(:small, side, class: "crm-tree-side")])
      end
    ])
  end

  def expense_tree_bal_class(balance)
    return " is-zero"   if balance.zero?
    return " is-credit" if balance.positive?

    " is-debit"
  end

  # One row of the tree, drawn like GitHub's file tree (Primer TreeView): a
  # chevron, a folder or file octicon, the name on one line, then the figures
  # in fixed columns. `summary` makes it the clickable <summary> of a
  # <details>; `flat` (no chevron) keeps the chevron's width as indent so its
  # icon lines up with the folders beside it.
  #
  #   icon  — "fa-folder" draws a folder (open while its branch is); anything
  #           else draws a file
  #   count — a counter after the name, for "how many entries are under here"
  #   meta  — muted text after the name on the same line (an entry's voucher
  #           code and date)
  #   muted — dims a row that carries no figures at all
  #
  # `share` is still accepted from the callers but no longer drawn.
  def crm_tree_row(title, figures, summary: false, flat: false, leaf: false,
                   icon: nil, count: nil, meta: nil, muted: false,
                   share: nil, href: nil, href_title: nil)
    classes = ["crm-tree-row"]
    classes << "crm-tree-row--flat" if flat
    classes << "crm-tree-leaf" if leaf
    classes << "crm-tree-row--muted" if muted

    label = content_tag(:span, class: "crm-tree-label") do
      safe_join([
        content_tag(:span, title.to_s, class: "crm-tree-name", title: title.to_s),
        (content_tag(:span, meta, class: "crm-tree-meta") if meta.present?)
      ].compact)
    end

    # A branch's folder shows open while the branch is (CSS swaps the two on
    # details[open]).
    node_icon =
      if icon.blank?
        nil
      elsif icon == "fa-folder"
        content_tag(:span, class: "crm-tree-icon crm-tree-icon--folder", aria: { hidden: true }) do
          summary ? safe_join([tree_octicon(:folder, "is-closed"), tree_octicon(:folder_open, "is-open")])
                  : tree_octicon(:folder)
        end
      else
        content_tag(:span, tree_octicon(:file), class: "crm-tree-icon crm-tree-icon--file", aria: { hidden: true })
      end

    # The drill-through. Rendered as the LAST child rather than wrapping the
    # row, because a <summary> that contains an <a> swallows the click that is
    # meant to open the branch — this way the chevron still toggles and the
    # arrow navigates.
    #
    # A row with nowhere to go still reserves the arrow's width: without it that
    # row's figures sat one arrow further right than its neighbours'.
    jump =
      if href.present?
        link_to(href, class: "crm-tree-jump", title: (href_title || "View records"),
                "aria-label": (href_title || "View records")) do
          tag.i(nil, class: "fas fa-arrow-right", aria: { hidden: true })
        end
      else
        content_tag(:span, "", class: "crm-tree-jump-slot", aria: { hidden: true })
      end

    body = safe_join([
      (content_tag(:span, tree_octicon(:chevron), class: "crm-tree-caret", aria: { hidden: true }) if summary),
      node_icon,
      label,
      (content_tag(:span, count, class: "crm-tree-badge") if count.present? && count.to_i.positive?),
      content_tag(:span, figures, class: "crm-tree-figs"),
      jump
    ].compact)

    content_tag(summary ? :summary : :div, body, class: classes.join(" "))
  end

  # GitHub's octicons (MIT), 16px: chevron-right, file-directory-fill,
  # file-directory-open-fill and file — the shapes its file tree draws.
  TREE_OCTICONS = {
    chevron:     "M6.22 3.22a.75.75 0 0 1 1.06 0l4.25 4.25a.75.75 0 0 1 0 1.06l-4.25 4.25a.751.751 0 0 1-1.042-.018.751.751 0 0 1-.018-1.042L9.94 8 6.22 4.28a.75.75 0 0 1 0-1.06Z",
    folder:      "M1.75 1A1.75 1.75 0 0 0 0 2.75v10.5C0 14.216.784 15 1.75 15h12.5A1.75 1.75 0 0 0 16 13.25v-8.5A1.75 1.75 0 0 0 14.25 3H7.5a.25.25 0 0 1-.2-.1l-.9-1.2C6.07 1.26 5.55 1 5 1H1.75Z",
    folder_open: "M.513 1.513A1.75 1.75 0 0 1 1.75 1h3.5c.55 0 1.07.26 1.4.7l.9 1.2a.25.25 0 0 0 .2.1H13a1 1 0 0 1 1 1v.5H2.75a.75.75 0 0 0 0 1.5h11.978a1 1 0 0 1 .994 1.117L15 13.25A1.75 1.75 0 0 1 13.25 15H1.75A1.75 1.75 0 0 1 0 13.25V2.75c0-.464.184-.91.513-1.237Z",
    file:        "M2 1.75C2 .784 2.784 0 3.75 0h6.586c.464 0 .909.184 1.237.513l2.914 2.914c.329.328.513.773.513 1.237v9.586A1.75 1.75 0 0 1 13.25 16h-9.5A1.75 1.75 0 0 1 2 14.25Zm1.75-.25a.25.25 0 0 0-.25.25v12.5c0 .138.112.25.25.25h9.5a.25.25 0 0 0 .25-.25V6h-2.75A1.75 1.75 0 0 1 9 4.25V1.5Zm6.75.062V4.25c0 .138.112.25.25.25h2.688l-.011-.013-2.914-2.914-.013-.011Z"
  }.freeze

  def tree_octicon(name, extra_class = nil)
    content_tag(:svg, tag.path(d: TREE_OCTICONS.fetch(name)),
                class: ["crm-octicon", extra_class].compact.join(" "),
                viewBox: "0 0 16 16", width: 16, height: 16, fill: "currentColor", "aria-hidden": "true")
  end

  # "D: 1,200.00 · C: 0.00", with the numbers picked out from their labels.
  def crm_tree_figures(pairs)
    safe_join(
      pairs.map { |label, value| safe_join(["#{label}: ", content_tag(:b, expense_amount(value))]) },
      " · "
    )
  end

  def expense_amount(value)
    number_with_precision(value.to_f, precision: 2, delimiter: ',')
  end

  def totals_for(expense_type, totals, key)
    safe_totals = totals || {}

    identifier = if expense_type.respond_to?(:id) && expense_type.id.present?
                   expense_type.id
                 else
                   key
                 end

    safe_totals[identifier] || { debit: 0.0, credit: 0.0, balance: 0.0 }
  end

  def get_data_for_expenses_csv
    temp=[]
    @expenses.each do |d|
      first = d.id
      second = d.expense_entries.joins(:expense_type).group(:expense_type).sum(:amount).map{ |d| d.first.title.to_s + ':' + d.last.to_s }
      third = d.expense.to_f.round(2)
      forth = d.credit.to_f.round(2)
      fifth = Account.where(id: d.expense_entries.distinct.pluck(:account_id)).pluck(:title).to_s
      sixth = d.comment
      seventh = d.expense_entries.distinct.pluck(:comment)
      eight = d.created_at.strftime('%d%b%y') != d.updated_at.strftime('%d%b%y') ? d.updated_at.strftime("%d%b%y at %H:%M%p") : d.created_at.strftime("%d%b%y at %H:%M%p")
      temp.push([first, second, third, forth, fifth, sixth, seventh, eight])
    end
    temp.push([nil, 'Total:', @expense_payment_total, nil, nil, nil, nil])

    return temp
  end

  def sort_logs_data
    created_by_ids = current_user.created_by_ids_list_to_view
    @all_users = User.where('company_type=? or created_by_id=?', current_user.company_type, created_by_ids).pluck(:id, :name)
    @sorted_data = []
    @q.result.each do |d|
      @sorted_data << {
                        event: d.event,
                        user: @all_users.to_h[d&.whodunnit.to_i],
                        date: d.created_at.strftime("%d-%m-%y"),
                        id: d.item ? d.item&.expense&.id : d&.changeset&.try(:[], 'expense_id')&.compact&.first.to_i ,
                        account: d.item&.account&.title,
                        type: d.item&.expense_type&.title,
                        debit_1: d&.changeset&.try(:[], 'amount')&.first.to_i,
                        debit_2: d&.changeset&.try(:[], 'amount')&.last.to_i,
                        credit_1: d&.changeset&.try(:[], 'credit')&.first.to_i,
                        credit_2: d&.changeset&.try(:[], 'credit')&.last.to_i,
                        summary_1: d&.changeset&.try(:[], 'comment')&.first,
                        summary_2: d&.changeset&.try(:[], 'comment')&.last
                        }
    end
  end
end