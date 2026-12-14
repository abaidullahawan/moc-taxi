# frozen_string_literal: true

# Server-side tabs for the converted CRM index pages.
#
# The tab strip used to be entirely client-side: every pane was rendered into
# the same response and `hidden` was toggled between them. Two costs came with
# that, and this concern is what removes both.
#
#   * every request paid for every pane. The expense-type index built both
#     listings, both totals rows, the templates, the reports and two directory
#     globs on every page load, and then showed one of them. Opening "All
#     records" still ran the archived query; opening it still globbed the PDF
#     and CSV directories off disk.
#
#   * a tab was not addressable. ?tab=logs did nothing, so a tab could not be
#     linked to, bookmarked, opened in a new window, or reached with the back
#     button — and the tree's own "Show empty types" link had to be special-
#     cased to come back to the pane it was clicked on.
#
# Now each tab is a real URL (?tab=<key>) that the controller reads, and index
# loads ONLY what that tab needs. The panes that are not showing render as empty
# <section>s, so the markup contract with crm_scaffold.js is unchanged.
#
# What a host controller does:
#
#   include CrmIndexTabs
#
#   def index
#     load_tab_data                       # dispatches on current_tab
#     ...
#   end
#
# and defines the per-tab loaders it needs (load_records_tab, load_archived_tab,
# ...). Anything not defined is simply skipped, so a controller opts in one tab
# at a time rather than having to implement all nine at once.
module CrmIndexTabs
  extend ActiveSupport::Concern

  # The tab keys these index pages use. Anything else in params[:tab] falls back
  # to :records rather than raising — a hand-typed or stale URL should land on
  # the default listing, not a 500.
  TABS = %w[records archived tree reports analytics import logs templates links].freeze

  # Tabs whose content is fetched over XHR after the pane opens (they already
  # carry a [data-crm-lazy] link), so a direct visit only needs the shell.
  LAZY_TABS = %w[analytics logs].freeze

  included do
    helper_method :current_tab, :tab_url, :tab_active?
  end

  # The tab this request is for. Always one of TABS.
  def current_tab
    @current_tab ||= begin
      requested = params[:tab].to_s
      TABS.include?(requested) ? requested : 'records'
    end
  end

  def tab_active?(key)
    current_tab == key.to_s
  end

  # The URL for one tab: this same index, with ?tab= set and the pagination
  # dropped.
  #
  # Ransack params are deliberately KEPT. A filtered listing is the thing a user
  # would most want to carry between tabs (Records and Archived read `q` and `d`
  # respectively, and Logs reads its own `q`), and dropping them would silently
  # widen the result set when switching tabs. `page` is dropped because page 4
  # of one tab means nothing on another.
  def tab_url(key)
    url_for(request.query_parameters.except('page', 'tab')
                   .merge(tab: key.to_s, only_path: true))
  end

  private

  # Dispatch to the loader for the current tab, plus the loaders every tab needs
  # (the header counts, which the tab strip itself prints).
  #
  # Each loader is optional: `respond_to?` rather than a bare send, so a host
  # controller can adopt this one tab at a time.
  def load_tab_data
    load_tab_common_once
    return if LAZY_TABS.include?(current_tab)

    run_tab_loader(:"load_#{current_tab}_tab")
  end

  def run_tab_loader(name)
    send(name) if respond_to?(name, true)
  end

  # load_tab_common is the one loader an export path may also need (it builds
  # the Ransack search the export iterates). Guard it so a controller whose
  # handle_index_exports calls it does not then run the same queries again when
  # load_tab_data follows.
  def load_tab_common_once
    return if @crm_tab_common_loaded

    @crm_tab_common_loaded = true
    run_tab_loader(:load_tab_common)
  end
end
