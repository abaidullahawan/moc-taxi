# frozen_string_literal: true

# Inline SVG icon set for pages served through the Bootstrap-free Tailwind
# shell (see ApplicationController::TAILWIND_PAGES).
#
# These live in a helper rather than an ERB partial on purpose: the path data
# contains `%>` (from `stroke-width="1.9"/>` style fragments and self-closing
# tags), and inside an .erb file ERB terminates the tag at the first `%>` it
# sees — which printed raw markup onto the page. Plain Ruby has no such
# problem, and it also keeps the SVG out of the render path entirely.
module DzIconsHelper
  DZ_ICON_STROKE = 'stroke="currentColor" stroke-width="1.9" ' \
                   'stroke-linecap="round" stroke-linejoin="round" fill="none"'

  # Each value is the inner markup of a 24x24 viewBox.
  DZ_ICON_PATHS = {
    id_card: '<rect x="2" y="4" width="20" height="16" rx="2" %<s>s/>' \
             '<circle cx="8" cy="11" r="2.2" %<s>s/>' \
             '<path d="M4.8 17c.5-1.6 1.8-2.4 3.2-2.4s2.7.8 3.2 2.4M15 9.5h4M15 13h4" %<s>s/>',
    buildings: '<path d="M3 21V7l6-3v17M9 21h12V11l-6-2M13 21v-4h4v4M6 9h.01M6 12h.01M6 15h.01" %<s>s/>',
    check: '<path d="m5 13 4 4L19 7" %<s>s/>',
    check_circle: '<circle cx="12" cy="12" r="9" %<s>s/><path d="m8.5 12 2.5 2.5 4.5-5" %<s>s/>',
    ban: '<circle cx="12" cy="12" r="9" %<s>s/><path d="m5.6 5.6 12.8 12.8" %<s>s/>',
    alert: '<circle cx="12" cy="12" r="9" %<s>s/><path d="M12 7.5v5M12 16.2h.01" %<s>s/>',
    search: '<circle cx="11" cy="11" r="7" %<s>s/><path d="M20 20l-3.6-3.6" %<s>s/>',
    dots: '<circle cx="6" cy="12" r="1.6" fill="currentColor"/>' \
          '<circle cx="12" cy="12" r="1.6" fill="currentColor"/>' \
          '<circle cx="18" cy="12" r="1.6" fill="currentColor"/>',
    sort: '<path d="M8 9.5 12 5.5l4 4M8 14.5l4 4 4-4" %<s>s/>',
    sort_up: '<path d="M7 14.5 12 9l5 5.5" %<s>s/>',
    sort_down: '<path d="M7 9.5 12 15l5-5.5" %<s>s/>',
    chevron: '<path d="m9 6 6 6-6 6" %<s>s/>',
    arrow_left: '<path d="M19 12H5M11 6l-6 6 6 6" %<s>s/>',
    shield: '<path d="M12 3 5 6v5.5c0 4 2.9 7.6 7 9.5 4.1-1.9 7-5.5 7-9.5V6l-7-3Z" %<s>s/>',
    calendar: '<rect x="3" y="5" width="18" height="16" rx="2" %<s>s/>' \
              '<path d="M8 3v4M16 3v4M3 10h18m-9 4.5 1.6 1.6 3-3" %<s>s/>',
    tag: '<path d="M3 12.5V4a1 1 0 0 1 1-1h8.5L21 11.5 12.5 20 3 12.5Z" %<s>s/>' \
         '<circle cx="7.5" cy="7.5" r="1.4" fill="currentColor"/>',
    receipt: '<path d="M5 3v18l2.5-1.6L10 21l2-1.6L14 21l2.5-1.6L19 21V3H5Z" %<s>s/>' \
             '<path d="M9 8h6M9 12h6" %<s>s/>',
    info: '<circle cx="12" cy="12" r="9" %<s>s/><path d="M12 11v5.5M12 7.8h.01" %<s>s/>',
    pen: '<path d="M4 20h4L18.5 9.5a2.83 2.83 0 0 0-4-4L4 16v4Zm9.5-13.5 4 4" %<s>s/>',
    chat: '<path d="M21 11.5a8.5 8.5 0 0 1-12.4 7.6L3.5 20.5l1.4-4.9A8.5 8.5 0 1 1 21 11.5Z" %<s>s/>',
    sync: '<path d="M20 11A8 8 0 0 0 6.3 6.3L4 8.5M4 5v3.5H7.5M4 13a8 8 0 0 0 13.7 4.7L20 15.5M20 19v-3.5h-3.5" %<s>s/>',
    users: '<circle cx="9" cy="8" r="3.2" %<s>s/>' \
           '<path d="M3 20c0-3.1 2.7-5.2 6-5.2s6 2.1 6 5.2M16 4.5a3.2 3.2 0 0 1 0 7M18 20c0-2.4-.9-4-2.4-4.7" %<s>s/>',
    coins: '<ellipse cx="12" cy="7" rx="7" ry="3.2" %<s>s/>' \
           '<path d="M5 7v10c0 1.7 3.1 3 7 3s7-1.3 7-3V7M5 12c0 1.7 3.1 3 7 3s7-1.3 7-3" %<s>s/>',
    close: '<path d="M6 6l12 12M18 6 6 18" %<s>s/>',
    plus: '<path d="M12 5v14M5 12h14" %<s>s/>',
    trash: '<path d="M4 7h16M9 7V5h6v2M6 7l1 13h10l1-13" %<s>s/>',
    clock: '<circle cx="12" cy="12" r="9" %<s>s/><path d="M12 7.5V12l3 1.8" %<s>s/>',
    download: '<path d="M12 4v10m0 0 4-4m-4 4-4-4M4.5 17.5V19a1.5 1.5 0 0 0 1.5 1.5h12a1.5 1.5 0 0 0 1.5-1.5v-1.5" %<s>s/>',
    printer: '<path d="M7 9V4h10v5M7 18H5.5A1.5 1.5 0 0 1 4 16.5v-5A1.5 1.5 0 0 1 5.5 10h13a1.5 1.5 0 0 1 1.5 1.5v5a1.5 1.5 0 0 1-1.5 1.5H17" %<s>s/>' \
             '<path d="M7 15h10v5H7z" %<s>s/>',
    filter: '<path d="M4 5h16l-6.2 7.3V19l-3.6-2v-4.7L4 5Z" %<s>s/>',
    layers: '<path d="m12 3 9 5-9 5-9-5 9-5Z" %<s>s/><path d="m3.5 12.5 8.5 4.7 8.5-4.7" %<s>s/>',
    file_pdf: '<path d="M13 3H7a1.5 1.5 0 0 0-1.5 1.5v15A1.5 1.5 0 0 0 7 21h10a1.5 1.5 0 0 0 1.5-1.5V8.5L13 3Z" %<s>s/>' \
              '<path d="M13 3v5.5h5.5M8.5 16.5h7" %<s>s/>',
    undo: '<path d="M4 9h9.5a5.5 5.5 0 1 1 0 11H8M4 9l4-4M4 9l4 4" %<s>s/>',
    # Summary KPI cards (summary_kpi_icon).
    trend: '<path d="M3 17l6-6 4 4 8-8M15 7h6v6" %<s>s/>',
    arrow_up: '<path d="M12 19V5M6 11l6-6 6 6" %<s>s/>',
    arrow_down: '<path d="M12 5v14M6 13l6 6 6-6" %<s>s/>',
    box: '<path d="m12 3 8 4.5v9L12 21l-8-4.5v-9L12 3Z" %<s>s/><path d="m4 7.5 8 4.5 8-4.5M12 12v9" %<s>s/>',
    cart: '<path d="M3 4h2l2.4 11.2a1 1 0 0 0 1 .8h9.2a1 1 0 0 0 1-.8L20 8H6.2" %<s>s/>' \
          '<circle cx="9" cy="20" r="1.3" fill="currentColor"/><circle cx="17" cy="20" r="1.3" fill="currentColor"/>',
    scale: '<path d="M12 4v16M8 20h8M5 7h14M5 7l-2.5 6a2.8 2.8 0 0 0 5 0L5 7Zm14 0-2.5 6a2.8 2.8 0 0 0 5 0L19 7Z" %<s>s/>',
    history: '<path d="M3.5 12a8.5 8.5 0 1 0 2.6-6.1L3.5 8.5M3.5 4v4.5H8M12 7.5V12l3 1.8" %<s>s/>',
    sticky_note: '<path d="M15 3H6a2 2 0 0 0-2 2v14a2 2 0 0 0 2 2h12a2 2 0 0 0 2-2V8l-5-5Z" %<s>s/>' \
                 '<path d="M14 3v5h5M8 13h8M8 17h5" %<s>s/>'
  }.freeze

  # The icon tile on a summary page's KPI card: CRM Summary's .dz-kpi-icon,
  # so both pages share one tile style. tone: nil (accent), :ink, :success,
  # :danger or :warning, matching the dz-kpi-icon modifiers.
  def summary_kpi_icon(name, tone = nil)
    tag.span(dz_icon(name, size: 19),
             class: ['dz-kpi-icon', ("dz-kpi-icon--#{tone}" if tone)],
             aria: { hidden: true })
  end

  # Renders one icon as inline SVG, inheriting currentColor.
  #   dz_icon(:check, size: 16)
  def dz_icon(name, size: 16, class: nil)
    inner = DZ_ICON_PATHS[name.to_sym]
    return ''.html_safe if inner.nil?

    css = binding.local_variable_get(:class)
    tag.svg(
      format(inner, s: DZ_ICON_STROKE).html_safe,
      width: size, height: size, viewBox: '0 0 24 24',
      class: css, aria: { hidden: true }
    )
  end
end
