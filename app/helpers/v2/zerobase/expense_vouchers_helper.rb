module V2::Zerobase::ExpenseVouchersHelper
  # Tree view of the voucher entries, grouped under their expense type.
  #
  # The first Tailwind pass replaced Bootstrap utilities and a jQuery
  # slideToggle with native <details>, which fixed the indenting but left the
  # tree hard to read: every expense type in the system got a row whether or not
  # anything was booked against it, so the handful of types that carried figures
  # sat in a list of a dozen "D: 0.00 · C: 0.00" lines. The rows also all looked
  # alike — a type with children, a type without, and a leaf entry were the same
  # weight — and there was no way to open or close the whole tree at once.
  #
  # What this version does differently:
  #
  #   * empty branches collapse away by default. A type with no entries of its
  #     own and no descendant that has any is dropped, unless the caller asks
  #     for them back (the "Show empty types" toggle in the header).
  #   * each row states what it is: a folder icon and an entry count for a
  #     grouping type, a receipt icon for an individual entry.
  #   * debit and credit are separate columns rather than one run-on string, so
  #     the figures line up down the tree instead of drifting with label length.
  #   * a branch that carries a net balance shows it, coloured by side.
  #   * Expand all / Collapse all drive the <details> elements from the header.
  #
  # Rendering stays server-side and the toggling stays native <details>; the
  # only JS is the two header buttons, wired in crm_scaffold.js.
  # entries_by_type is {} on the first render now: the tree draws collapsed and
  # a branch's rows are fetched when it is opened. entry_counts ({type_id => n})
  # and entry_peak carry the two things the collapsed view still needs — which
  # nodes are branches, and the scale the bars share — without loading a row.
  def expense_entry_voucher_tree(expense_types, totals, entries_by_type, show_empty: false,
                                 entry_counts: nil, entry_peak: 0.0, lazy_url: nil)
    all_types = Array(expense_types)
    # root? also takes a type that is its own parent (see ExpenseType.roots).
    roots     = all_types.select(&:root?)

    # A root whose parent sits outside the collection would otherwise vanish
    # from the tree entirely — treat it as a root of its own.
    known_ids = all_types.map(&:id).to_set
    roots += all_types.reject { |type| type.root? || known_ids.include?(type.parent_id) }

    unless show_empty
      roots = roots.select { |type| tree_branch_populated?(type, totals, entries_by_type) }
    end

    return expense_tree_empty_state if roots.blank?

    # The bar every row is scaled against: the largest turnover on any type or
    # any single entry, so branches and leaves share one scale. The entry side
    # is passed in when the rows themselves are not loaded.
    type_peak = totals.values.map { |r| r[:debit].to_f.abs + r[:credit].to_f.abs }.max.to_f
    loaded_entry_peak = entries_by_type.values.flatten
                                       .map { |e| e.debit.to_f.abs + e.credit.to_f.abs }.max.to_f
    peak = [type_peak, loaded_entry_peak, entry_peak.to_f].max

    # Totals roll up to the roots, so the roots sum to the whole tree. Every
    # root, not only the visible ones: a hidden root is one carrying nothing.
    all_roots = all_types.select { |type| type.root? || !known_ids.include?(type.parent_id) }
    grand = all_roots.each_with_object({ debit: 0.0, credit: 0.0 }) do |type, acc|
      acc[:debit]  += totals.dig(type.id, :debit).to_f
      acc[:credit] += totals.dig(type.id, :credit).to_f
    end

    content_tag(:div, class: "crm-tree",
                style: "--crm-tree-fig-w: #{expense_tree_figure_width(peak)}",
                data: { crm_tree: true, crm_tree_url: lazy_url, crm_tree_peak: peak,
                        crm_tree_show_empty: (show_empty ? "1" : nil) }.compact) do
      safe_join([
        expense_tree_toolbar(totals, entries_by_type, show_empty, entry_counts: entry_counts),
        crm_tree_grid(
          expense_tree_columns_head("Expense type / entry"),
          content_tag(:ul, class: "crm-tree-root") do
            safe_join(
              roots.sort_by { |type| type.title.to_s.downcase }
                   .map { |type| expense_type_tree_node(type, totals, entries_by_type,
                                                        show_empty: show_empty, peak: peak,
                                                        entry_counts: entry_counts) }
            )
          end,
          crm_tree_foot(crm_tree_columns(grand[:debit], grand[:credit]))
        )
      ])
    end
  end

  # Width of the Debit / Credit / Balance columns, sized to the widest figure the
  # tree can show. They were a fixed 6.5rem, which holds "999,999.99"; a
  # ten-digit total ("3,853,995,565.00") ran into the next column and the three
  # read as one number. Every row sits in its own flex line, so the columns can
  # only stay aligned if they share one width -- hence a single value set on the
  # tree (lazily opened branches render inside it and inherit it too).
  #
  # peak (a row's debit + credit) bounds every debit, credit and |balance| in
  # the tree, so its formatted length is the longest a figure gets; +1 for a
  # minus sign. ~0.5rem a character at the figures' 0.78rem tabular numerals.
  def expense_tree_figure_width(peak)
    chars = number_with_precision(peak.to_f.abs, precision: 2, delimiter: ",").length + 1
    "#{[6.5, (chars * 0.5) + 0.25].max}rem"
  end

  # NOTE: nothing here is `private`.
  #
  # partials/_tree_children renders ONE lazily-opened branch through the same
  # methods the server-rendered tree uses (expense_type_tree_node,
  # expense_entry_row, tree_branch_populated?), and a helper module is mixed
  # into the view context — where a private method is not callable from a
  # template. Marking the section private again would break the lazy branches
  # while leaving the initial render working, which is the kind of failure that
  # only shows up on click.

  # The strip above the tree: what it is totalling, and the two controls that
  # drive every <details> in it at once.
  def expense_tree_toolbar(totals, entries_by_type, show_empty, entry_counts: nil)
    # From the count map when the rows have not been loaded — the caption is the
    # one thing on a collapsed tree that still has to speak for the whole set.
    if entry_counts
      entry_count = entry_counts.values.sum
      type_count  = entry_counts.count { |_, n| n.to_i.positive? }
    else
      entry_count = entries_by_type.values.sum(&:size)
      type_count  = entries_by_type.keys.size
    end

    content_tag(:div, class: "crm-tree-toolbar") do
      safe_join([
        content_tag(:p, class: "crm-tree-caption") do
          safe_join([
            content_tag(:b, number_with_delimiter(entry_count)),
            " #{'entry'.pluralize(entry_count)} across ",
            content_tag(:b, number_with_delimiter(type_count)),
            " #{'expense type'.pluralize(type_count)}"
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

  def expense_tree_empty_state(show_empty = false)
    content_tag(:p, class: "crm-tree-blank") do
      safe_join([
        tag.i(nil, class: "fas fa-sitemap", aria: { hidden: true }),
        content_tag(:span, "No voucher entries have been booked against any expense type yet.")
      ])
    end
  end

  # True when this type, or anything under it, actually carries a figure or an
  # entry. This is what lets the default view drop the dead branches.
  def tree_branch_populated?(expense_type, totals, entries_by_type)
    return true if entries_by_type[expense_type.id].present?

    figures = totals[expense_type.id]
    return true if figures && (figures[:debit].to_f.nonzero? || figures[:credit].to_f.nonzero?)

    Array(expense_type.children).any? { |child| tree_branch_populated?(child, totals, entries_by_type) }
  end

  # `entry_counts` is {type_id => n}: how many entries a type holds, WITHOUT
  # loading them. That is what lets the first render decide whether a node is a
  # branch (needs a disclosure triangle) or a leaf, while the rows themselves
  # wait until the branch is opened.
  #
  # entries_by_type stays a parameter because _tree_children renders a
  # lazily-fetched branch through this same method, and there the rows ARE in
  # hand.
  def expense_type_tree_node(expense_type, totals, entries_by_type, show_empty: false, peak: 0.0,
                             entry_counts: nil)
    totals_for_type = totals[expense_type.id] || { debit: 0.0, credit: 0.0 }
    entries         = entries_by_type[expense_type.id] || []
    children        = build_children_nodes(expense_type, entries, totals, entries_by_type,
                                           show_empty: show_empty, peak: peak)

    # A node is a branch when it has child types or entries of its own — decided
    # from the counts when the rows have not been loaded.
    own_entry_count = entry_counts ? entry_counts[expense_type.id].to_i : entries.size
    child_types     = Array(expense_type.children)
    child_types     = child_types.select { |c| tree_branch_populated?(c, totals, entries_by_type) } unless show_empty
    is_branch       = children.present? || own_entry_count.positive? || child_types.present?

    figures = crm_tree_columns(totals_for_type[:debit], totals_for_type[:credit])

    turnover = totals_for_type[:debit].to_f.abs + totals_for_type[:credit].to_f.abs
    share    = peak.to_f.positive? ? (turnover / peak * 100) : 0
    href     = voucher_entries_drill_path(expense_type)

    content_tag(:li, class: "crm-tree-node") do
      unless is_branch
        crm_tree_row(expense_type.title, figures,
                     flat: true, icon: "fa-folder", muted: tree_row_zero?(totals_for_type),
                     share: share, href: href,
                     href_title: "View #{expense_type.title} voucher entries")
      else
        # Collapsed, and its rows are fetched when it is opened
        # (initExpenseTree -> ExpenseVouchersController#tree_children). `children`
        # is rendered inline only when this node was itself produced by that
        # endpoint, which is how a lazily-opened branch's own sub-branches keep
        # working without a second round trip per level.
        badge = if entry_counts
                  descendant_entry_count_from(expense_type, entry_counts)
                else
                  descendant_entry_count(expense_type, entries_by_type)
                end

        content_tag(:details, class: "crm-tree-branch",
                    data: { crm_tree_branch: expense_type.id }) do
          safe_join([
            crm_tree_row(expense_type.title, figures,
                         summary: true, icon: "fa-folder",
                         count: badge,
                         share: share, href: href,
                         href_title: "View #{expense_type.title} voucher entries"),
            content_tag(:ul, safe_join(children), class: "crm-tree-sub")
          ])
        end
      end
    end
  end

  # The voucher-entries list scoped to this type, using the same Ransack key
  # that list's own filter bar posts.
  def voucher_entries_drill_path(expense_type)
    return nil if expense_type.id.blank?

    expense_entry_vouchers_path("q[expense_type_id_in][]": expense_type.id)
  rescue StandardError
    nil
  end

  # How many entries hang off this type, counting everything below it — the
  # number the branch row shows as its badge.
  def descendant_entry_count(expense_type, entries_by_type)
    own = (entries_by_type[expense_type.id] || []).size
    own + Array(expense_type.children).sum { |child| descendant_entry_count(child, entries_by_type) }
  end

  # The same figure from a {type_id => n} count map, so the collapsed first
  # render can label its branches without loading a single entry row.
  def descendant_entry_count_from(expense_type, counts)
    counts[expense_type.id].to_i +
      Array(expense_type.children).sum { |child| descendant_entry_count_from(child, counts) }
  end

  def build_children_nodes(expense_type, entries, totals, entries_by_type, show_empty: false, peak: 0.0)
    child_nodes = []

    children = Array(expense_type.children)
    unless show_empty
      children = children.select { |child| tree_branch_populated?(child, totals, entries_by_type) }
    end

    if children.present?
      child_nodes += children.sort_by { |child| child.title.to_s.downcase }
                             .map { |child| expense_type_tree_node(child, totals, entries_by_type,
                                                                   show_empty: show_empty, peak: peak) }
    end

    if entries.present?
      child_nodes += entries.sort_by { |entry| entry.created_at || Time.zone.at(0) }
                            .map { |entry| expense_entry_row(entry, peak: peak) }
    end

    child_nodes
  end

  # A leaf: one voucher entry. It links to the voucher it belongs to, so the
  # tree is a way into the record rather than a dead end.
  def expense_entry_row(entry, peak: 0.0)
    figures = crm_tree_columns(entry.debit, entry.credit)

    turnover = entry.debit.to_f.abs + entry.credit.to_f.abs
    share    = peak.to_f.positive? ? (turnover / peak * 100) : 0

    href =
      if entry.expense_voucher_id.present?
        begin
          v2_route("v2_#{@pos_setting_sys_type_downcase}_expense_voucher_path", entry.expense_voucher_id)
        rescue StandardError
          nil
        end
      end

    content_tag(:li, class: "crm-tree-node") do
      crm_tree_row(entry_label(entry), figures,
                   flat: true, leaf: true, icon: "fa-receipt",
                   meta: entry_meta(entry), share: share, href: href,
                   href_title: "Open this voucher")
    end
  end

  def entry_label(entry)
    entry.comment.presence || "Entry ##{entry.id}"
  end

  # The voucher code and the booking date, shown small under the entry's label.
  def entry_meta(entry)
    voucher = entry.expense_voucher
    code    = voucher&.code.presence || "Voucher ##{entry.expense_voucher_id}"

    parts = [code]
    parts << l(entry.created_at.to_date, format: :long) if entry.created_at.present?
    parts.join(" · ")
  end

  # crm_tree_columns and the column head both live in ExpenseTypesHelper, which
  # this shares with the expense-type and expense-bill trees — all three Tree
  # views draw the same three columns on the same track widths, so keeping one
  # copy is what stops them drifting apart again.

  def tree_row_zero?(figures)
    figures[:debit].to_f.zero? && figures[:credit].to_f.zero?
  end
end
