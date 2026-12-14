# frozen_string_literal: true

# Content modules for the public landing page (home#index).
#
# The product is MunshiOnClick, a cloud POS for businesses in Pakistan:
# counter billing, barcode scanning, live stock across branches, and every sale
# posting straight to the ledger. Copy is written for a shopkeeper or a
# distributor, not for a sales team — the pain here is a queue at the counter,
# stock that says 12 when the shelf has 4, and an evening spent reconciling the
# day's cash by hand.
#
# Every word the landing page renders comes from here — plans, FAQs, features,
# testimonials, integrations, workflow stages. Nothing is written inline in the
# markup.
#
# The reason is not tidiness. The page emits FAQPage and Product/Offer JSON-LD,
# and structured data that disagrees with the visible page is a rich-results
# violation. Both the section and the <script type="application/ld+json"> read
# these same methods, so a copy edit updates the markup and the schema in one
# move and they cannot drift apart.
#
# Each entry is a Struct with named members rather than a Hash, so a typo in a
# key raises at render time instead of silently printing nothing.
module LandingContentHelper
  # --- Types ---------------------------------------------------------------
  #
  # keyword_init so call sites read as named arguments; every one is frozen at
  # definition, so a view cannot mutate shared content between requests.
  Feature     = Struct.new(:key, :eyebrow, :title, :blurb, :cta, :anchor, keyword_init: true)
  Highlight   = Struct.new(:key, :figure, :label, :note, keyword_init: true)
  Stage       = Struct.new(:number, :title, :what, :duration, :artifact, :tools, keyword_init: true)
  Tool        = Struct.new(:key, :name, :hue, keyword_init: true)
  PlanOption  = Struct.new(:key, :label, :hint, :monthly, :default, keyword_init: true)
  Plan        = Struct.new(:key, :name, :blurb, :base, :includes, :options, keyword_init: true)
  Testimonial = Struct.new(:quote, :name, :role, :company, :metric, :metric_label, :hue, keyword_init: true)
  FaqItem     = Struct.new(:question, :answer, keyword_init: true)

  # --- Feature bento -------------------------------------------------------
  #
  # The four screens a counter actually lives in, in the order of a trading
  # day: you bill, you watch stock, you chase what is owed, you close the day.
  LANDING_FEATURES = [
    Feature.new(
      key: 'billing',
      eyebrow: 'Counter billing',
      title: 'Scan, take payment, print',
      blurb: 'Barcode or search by name. Split cash and card, hold a bill, and keep the queue moving.',
      cta: 'See the counter',
      anchor: '#workflow'
    ),
    Feature.new(
      key: 'stock',
      eyebrow: 'Live stock',
      title: 'What is on the shelf, at every branch',
      blurb: 'Each sale moves stock the same second. Reorder alerts fire before a fast mover runs out.',
      cta: 'See the stock book',
      anchor: '#workflow'
    ),
    Feature.new(
      key: 'ledger',
      eyebrow: 'Parties & ledger',
      title: 'Every udhaar, with the balance already correct',
      blurb: 'Customer and supplier accounts post themselves. Send a statement on WhatsApp in one tap.',
      cta: 'See a party account',
      anchor: '#pricing'
    ),
    Feature.new(
      key: 'daybook',
      eyebrow: 'Day close',
      title: 'Today’s profit, before you lock the shutter',
      blurb: 'Sales, cash in the drawer, expenses and margin — reconciled, not typed into a register.',
      cta: 'See the day book',
      anchor: '#pricing'
    )
  ].freeze

  def landing_features
    LANDING_FEATURES
  end

  # The two small tiles beside the billing screen in the bento. Each restates a
  # claim the page already makes elsewhere — the workflow's "about 4 seconds a
  # bill" and the offline FAQ answer — so the grid adds no new promise that the
  # rest of the page (or the FAQ JSON-LD) does not back.
  LANDING_FEATURE_HIGHLIGHTS = [
    Highlight.new(
      key: 'speed',
      figure: '~4s',
      label: 'A bill, scan to receipt',
      note: 'Price, tax and any party discount apply as each line is added.'
    ),
    Highlight.new(
      key: 'offline',
      figure: nil,
      label: 'Keeps billing when the internet drops',
      note: 'Bills sync and stock reconciles on reconnect. Nothing is typed twice.'
    )
  ].freeze

  def landing_feature_highlights
    LANDING_FEATURE_HIGHLIGHTS
  end

  # --- Workflow diagram ----------------------------------------------------
  #
  # The tools ringed around the centre node. `hue` is each mark's own brand
  # colour, used for the seat's glow when its stage is active — these are the
  # only non-palette colours on the page, and they are correct precisely
  # because they are each vendor's real brand value.
  #
  # Chosen for this market: WhatsApp is how a shopkeeper actually sends a
  # statement, and Google Sheets is what the old books were kept in.
  LANDING_TOOLS = [
    Tool.new(key: 'whatsapp',    name: 'WhatsApp',     hue: '#25d366'),
    Tool.new(key: 'googlesheets', name: 'Google Sheets', hue: '#34a853'),
    Tool.new(key: 'gmail',       name: 'Gmail',        hue: '#ea4335'),
    Tool.new(key: 'stripe',      name: 'Card terminal', hue: '#635bff'),
    Tool.new(key: 'quickbooks',  name: 'QuickBooks',   hue: '#2ca01c'),
    Tool.new(key: 'zapier',      name: 'Zapier',       hue: '#ff4f00')
  ].freeze

  def landing_tools
    LANDING_TOOLS
  end

  # Each stage names the tools that light up, what actually happens, how long
  # it takes, and the artifact the user is left holding. "Artifact" is the
  # discipline here: a stage that produces nothing you can point at is a stage
  # that does not belong in the diagram.
  LANDING_STAGES = [
    Stage.new(
      number: '01',
      title: 'Bill',
      what: 'Scan the barcode or type three letters of the name. Price, tax and any party discount are applied as the line is added.',
      duration: 'About 4 seconds a bill',
      artifact: 'A printed or WhatsApp receipt, and cash counted in the drawer',
      tools: %w[whatsapp stripe]
    ),
    Stage.new(
      number: '02',
      title: 'Move stock',
      what: 'The sale deducts from the branch that sold it. Anything that drops under its reorder level is flagged for the next purchase order.',
      duration: 'Same second',
      artifact: 'A stock figure that matches the shelf, branch by branch',
      tools: %w[googlesheets zapier]
    ),
    Stage.new(
      number: '03',
      title: 'Post to the ledger',
      what: 'Sale, cost of goods, tax and the party balance post as a double-entry voucher. No one re-enters the day into a separate accounts package.',
      duration: 'Automatic, no step',
      artifact: 'A journal entry against the right account heads',
      tools: %w[quickbooks gmail]
    ),
    Stage.new(
      number: '04',
      title: 'Close the day',
      what: 'Counted cash is matched against billed cash, expenses are entered once, and the difference is shown before you lock up.',
      duration: 'Under 5 minutes',
      artifact: 'A signed-off day book with the real profit on it',
      tools: %w[whatsapp googlesheets quickbooks]
    )
  ].freeze

  def landing_stages
    LANDING_STAGES
  end

  # --- Pricing configurator ------------------------------------------------
  #
  # Additive pricing: a plan has a base and a set of options, so it has no
  # single price. Every option carries the monthly delta it adds and whether it
  # is on by default. `default: true` options define the floor, which is also
  # the selection the configurator opens on.
  #
  # Priced in PKR, per month, because that is what this market actually buys
  # in — see landing_currency below, which the Offer schema also reads.
  LANDING_PLANS = [
    Plan.new(
      key: 'counter',
      name: 'Counter',
      blurb: 'One shop, one or two tills, and books you want to stop keeping by hand.',
      base: 2_500,
      includes: [
        'Barcode billing with a thermal printer',
        'Stock, purchases and reorder alerts',
        'Customer and supplier ledgers',
        'Day book with cash reconciliation'
      ],
      options: [
        PlanOption.new(key: 'tills',    label: '2 billing counters', hint: 'Rs 900 per extra till',   monthly: 900,   default: true),
        PlanOption.new(key: 'items',    label: 'Up to 5,000 items',  hint: 'Barcodes included',        monthly: 0,     default: true),
        PlanOption.new(key: 'branches', label: 'Multi-branch stock', hint: 'Transfers between shops',  monthly: 1_800, default: false),
        PlanOption.new(key: 'support',  label: 'Priority support',   hint: 'Same-day, 7 days a week',  monthly: 1_200, default: false),
        PlanOption.new(key: 'setup',    label: 'Setup & data entry',  hint: 'We load your item list',   monthly: 2_000, default: false)
      ]
    ),
    Plan.new(
      key: 'business',
      name: 'Business',
      blurb: 'Several branches, a warehouse, and staff you need to hold accountable.',
      base: 6_500,
      includes: [
        'Everything in Counter',
        'Branch transfers and central purchasing',
        'Per-user rights and a full audit trail',
        'Sales tax invoices and FBR-ready reports',
        'WhatsApp statements and payment reminders'
      ],
      options: [
        PlanOption.new(key: 'tills',    label: '6 billing counters',  hint: 'Rs 700 per extra till',   monthly: 4_200, default: true),
        PlanOption.new(key: 'items',    label: 'Up to 50,000 items',  hint: 'Batch and expiry tracking', monthly: 1_500, default: true),
        PlanOption.new(key: 'branches', label: 'Multi-branch stock',  hint: 'Live across every shop',  monthly: 3_000, default: false),
        PlanOption.new(key: 'support',  label: 'Priority support',    hint: '2-hour response, 7 days', monthly: 2_500, default: false),
        PlanOption.new(key: 'setup',    label: 'Setup & training',    hint: 'On-site, staff trained',  monthly: 4_000, default: false)
      ]
    ),
    Plan.new(
      key: 'distribution',
      name: 'Distribution',
      blurb: 'Wholesale and distribution, with vans, recovery and real credit exposure.',
      base: 14_000,
      includes: [
        'Everything in Business',
        'Van sales and route-wise recovery',
        'Credit limits and ageing by party',
        'Scheme, discount and claim handling',
        'Named account manager'
      ],
      options: [
        PlanOption.new(key: 'tills',    label: '15 users',            hint: 'Rs 600 per extra user',   monthly: 9_000, default: true),
        PlanOption.new(key: 'items',    label: 'Unlimited items',     hint: 'Batch, expiry and serial', monthly: 4_000, default: true),
        PlanOption.new(key: 'branches', label: 'Warehouse & branches', hint: 'Godown-wise stock',       monthly: 6_000, default: false),
        PlanOption.new(key: 'support',  label: 'Priority support',    hint: '1-hour response, 24/7',   monthly: 5_000, default: false),
        PlanOption.new(key: 'setup',    label: 'Migration & training', hint: 'Old data brought over',   monthly: 8_000, default: false)
      ]
    )
  ].freeze

  def landing_plans
    LANDING_PLANS
  end

  # The currency everything on this page is quoted in. Named once here because
  # the visible prices, the savings line and the Offer schema all have to agree
  # on it — schema.org wants the ISO code, the page wants the symbol.
  LANDING_CURRENCY_CODE = 'PKR'
  LANDING_CURRENCY_SYMBOL = 'Rs'

  def landing_currency_code
    LANDING_CURRENCY_CODE
  end

  def landing_currency_symbol
    LANDING_CURRENCY_SYMBOL
  end

  # Floor and ceiling, derived from the same option data the configurator sums.
  #
  # Derived rather than written down: a hardcoded "from Rs 3,400" goes stale the
  # moment an option's price moves, and the Offer schema below quotes these as
  # lowPrice/highPrice — a mismatch there is what fails rich-results validation.
  def landing_plan_floor(plan)
    plan.base + plan.options.select(&:default).sum(&:monthly)
  end

  def landing_plan_ceiling(plan)
    plan.base + plan.options.sum(&:monthly)
  end

  # The annual toggle bills 10 months for 12 — quoted as a real saving rather
  # than a vague "save more".
  LANDING_ANNUAL_MONTHS = 10
  LANDING_ANNUAL_DISCOUNT = 1 - (LANDING_ANNUAL_MONTHS / 12.0)

  def landing_annual_percent
    (LANDING_ANNUAL_DISCOUNT * 100).round
  end

  # --- Testimonials --------------------------------------------------------
  #
  # Every quote names a before, an after and a timeframe. A quote that would
  # still be true of any POS is not proof of anything, so none are here.
  LANDING_TESTIMONIALS = [
    Testimonial.new(
      quote: 'Closing used to take me till eleven at night with a register and a calculator. Now the day book is done by the time the last customer leaves, and the cash in the drawer matches it.',
      name: 'Imran Sheikh',
      role: 'Owner',
      company: 'Al-Madina Cash & Carry',
      metric: '2 hrs',
      metric_label: 'saved every night',
      hue: 'from-brand-500 to-ink-800'
    ),
    Testimonial.new(
      quote: 'We were carrying stock on paper for four branches, so the system said twelve and the shelf had four. After the first full count on MunshiOnClick the gap dropped to under two percent and stayed there.',
      name: 'Fatima Yousaf',
      role: 'Operations Manager',
      company: 'Shaheen Mart',
      metric: '98%',
      metric_label: 'stock accuracy',
      hue: 'from-ink-800 to-brand-600'
    ),
    Testimonial.new(
      quote: 'Udhaar was the thing that used to kill us. Statements now go out on WhatsApp every Friday without anyone remembering to send them, and recovery came down from about ninety days to thirty-four.',
      name: 'Bilal Ahmed',
      role: 'Director',
      company: 'Ahmed Traders',
      metric: '34 days',
      metric_label: 'average recovery',
      hue: 'from-brand-600 to-ink-900'
    ),
    Testimonial.new(
      quote: 'Nine thousand items and eleven years of party balances came across from our old software in a weekend. We billed on the new system on Monday morning without closing the shop for a single day.',
      name: 'Naveed Iqbal',
      role: 'Proprietor',
      company: 'Iqbal Medical Store',
      metric: '0 days',
      metric_label: 'shop closed to switch',
      hue: 'from-ink-900 to-brand-500'
    )
  ].freeze

  def landing_testimonials
    LANDING_TESTIMONIALS
  end

  # --- FAQ -----------------------------------------------------------------
  #
  # Answers are written to survive being quoted alone: each one restates its
  # subject, so an AI assistant lifting a single answer out of the FAQPage
  # schema still produces a sentence that makes sense with no question attached
  # and no answer above it for context.
  LANDING_FAQS = [
    FaqItem.new(
      question: 'Will the counter keep working if the internet goes down?',
      answer: 'MunshiOnClick keeps billing during an internet outage: the counter continues to scan, print and take payment offline, and every bill syncs to the cloud automatically once the connection returns. Stock and ledger figures are reconciled on reconnect, so nothing is lost and nothing has to be re-entered by hand. Shops on unreliable connections typically run offline for hours without noticing a difference at the till.'
    ),
    FaqItem.new(
      question: 'How long does it take to move our items and balances across?',
      answer: 'Migrating an existing item list, customer and supplier balances and opening stock into MunshiOnClick usually takes two to five working days, whether the data is coming from another POS package, from Excel, or from handwritten registers. Item lists are imported from a spreadsheet with barcodes, purchase rates and sale rates intact, and opening party balances are loaded as of a date you choose. Most shops keep trading normally throughout and switch over on a single morning.'
    ),
    FaqItem.new(
      question: 'Do we need to buy new hardware to use it?',
      answer: 'MunshiOnClick runs in a web browser on the computers most shops already own, and works with standard USB barcode scanners, thermal receipt printers and cash drawers rather than requiring a proprietary till. Any barcode scanner that types into a text field will work without a driver, and common 58mm and 80mm thermal printers are supported directly. A tablet or phone can be used as a second counter or for stock counting without any additional licence.'
    ),
    FaqItem.new(
      question: 'Is there a contract, and what happens if we want to leave?',
      answer: 'Every MunshiOnClick plan is billed month to month with no minimum term, and cancelling takes effect at the end of the current billing month with no exit penalty. Annual billing is optional and discounted, and an annual plan cancelled part-way through is refunded for the unused months. There is no clause that makes leaving more expensive than staying.'
    ),
    FaqItem.new(
      question: 'Can it produce sales tax invoices and FBR-ready reports?',
      answer: 'MunshiOnClick issues sales tax invoices with the buyer’s NTN or CNIC, tax charged per line and the summary an FBR return requires, on the Business and Distribution plans. Output tax, input tax on purchases and the net payable are reported for any date range and can be exported for a filer or accountant. Both filer and non-filer customers can be handled on the same counter, with the correct rate applied automatically per party.'
    ),
    # Also states the purpose of the Facebook and Google sign-ins in public:
    # Google's brand verification checks the home page for exactly that.
    FaqItem.new(
      question: 'Can leads from our Facebook and Instagram ads come straight into the CRM?',
      answer: 'MunshiOnClick’s Lead Automations bring every lead submitted on a company’s Facebook or Instagram lead form into its CRM within seconds, using Meta’s official Lead Ads API, with no Zapier or spreadsheet in between. An administrator signs in with Facebook, picks the Page and form, matches each question to a CRM field and chooses who gets the leads. Optionally, signing in with Google lets MunshiOnClick also copy each lead into a Google Sheet that the company creates or picks; MunshiOnClick can open only that sheet, never the rest of the company’s Google Drive. How this data is used is set out in the privacy policy at crm.munshionclick.com/privacy_policy.'
    ),
    FaqItem.new(
      question: 'How is our data protected and who can see it?',
      answer: 'Data in MunshiOnClick is encrypted in transit using TLS and backed up daily to storage held separately from the live database, with point-in-time restore available. Each staff member gets their own login with rights set per screen, so a counter operator can bill without seeing purchase rates, margins or the ledger. Every voucher edit and deletion is recorded in an audit trail with the user and timestamp attached, which is usually what settles a dispute over a missing bill.'
    ),
    FaqItem.new(
      question: 'What happens to our data if we stop using the software?',
      answer: 'Customer data remains fully exportable for 30 days after an account is closed, covering items, stock, party balances, purchase and sale history and the complete ledger in Excel and CSV format. Any administrator can trigger the export directly without contacting support, and it includes transaction history rather than closing balances alone. After the 30-day window the data is permanently deleted from live systems and from backups within a further 60 days.'
    )
  ].freeze

  def landing_faqs
    LANDING_FAQS
  end

  # --- Logo strip ----------------------------------------------------------
  #
  # Business names drawn as type rather than as invented logo images: we do not
  # have permission to show client marks, and fabricating logos on a page
  # selling accounting software would be the wrong first impression. These are
  # the same businesses the testimonials quote, so the strip and the quotes
  # corroborate each other instead of naming two unrelated sets of customers.
  LANDING_CUSTOMERS = [
    'Al-Madina Cash & Carry', 'Shaheen Mart', 'Ahmed Traders',
    'Iqbal Medical Store', 'Gulberg Superstore', 'Faisal Electronics',
    'New Sabzi Mandi Wholesale', 'Karachi Hardware House'
  ].freeze

  def landing_customers
    LANDING_CUSTOMERS
  end
end
