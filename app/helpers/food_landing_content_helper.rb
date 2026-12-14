# frozen_string_literal: true

# Content for the restaurant landing page (home/food, served on
# food.munshionclick.com).
#
# The product is the MunshiOnClick Restaurant module: tables, kitchen tickets,
# a kitchen screen, delivery, billing and the night's reports, with every bill
# posting to the books as a normal sale. Copy is written for a restaurant,
# café or fast-food owner: the pain is an order that reaches the kitchen
# wrong, a table nobody knows the bill for, and a night's cash that does not
# match the sales.
#
# Every claim here comes from doc/Restaurant_Brochure.pdf, doc/Restaurant_FAQ.pdf
# and doc/Restaurant_Sales_Pitch_Roman_Urdu.pdf. Two things the module does
# NOT do, per the sales kit, so nothing here may imply them: stock goes down
# per dish, not per ingredient, and one order's bill cannot be split between
# guests.
#
# Deliberately absent, unlike the POS page:
#   - prices. The sales kit quotes a package after the demo, by branches and
#     users, so there is no published price to put in a configurator or in
#     Offer schema.
#   - customer names and testimonials. None have been collected for this
#     product yet, and invented ones on a public page would be fake reviews.
#
# Same rule as LandingContentHelper: the page and its FAQPage JSON-LD both read
# these methods, so the visible answers and the structured data cannot drift.
# Reuses that helper's Structs so the shared partials take either product.
module FoodLandingContentHelper
  Feature   = LandingContentHelper::Feature
  Highlight = LandingContentHelper::Highlight
  Stage     = LandingContentHelper::Stage
  Tool      = LandingContentHelper::Tool
  FaqItem   = LandingContentHelper::FaqItem

  # Where every "Book a demo" on the page goes: a WhatsApp chat with the
  # footer's number, message pre-filled (see ProductLandingHelper).
  FOOD_DEMO_MESSAGE = 'Hi, I would like a free 15-minute demo of the MunshiOnClick Restaurant system.'

  def food_demo_href
    landing_demo_href(FOOD_DEMO_MESSAGE)
  end

  # --- Feature bento -------------------------------------------------------
  #
  # The four screens of a service, in the order the night runs: the floor, the
  # order, the kitchen, and the owner watching all three.
  FOOD_FEATURES = [
    Feature.new(
      key: 'floor',
      eyebrow: 'Live floor',
      title: 'Every table, free or busy, at a glance',
      blurb: 'Busy tables show the order number, the running bill and how long guests have been seated. Move an order to another table, or merge two, in a couple of taps.',
      cta: 'See a night’s service',
      anchor: '#workflow'
    ),
    Feature.new(
      key: 'order',
      eyebrow: 'Order screen',
      title: 'Tap, tap, send to kitchen',
      blurb: 'The menu by category, or search by name. Every dish shows where it is in the kitchen, with Slip, Send to kitchen and Pay right under the order.',
      cta: 'See the order flow',
      anchor: '#workflow'
    ),
    Feature.new(
      key: 'kitchen',
      eyebrow: 'Kitchen screen',
      title: 'Oldest ticket first, nothing forgotten',
      blurb: 'Cooks tap a dish to move it from Preparing to Ready to Served. A ticket still waiting after 20 minutes is flagged on the dashboard.',
      cta: 'See the kitchen step',
      anchor: '#workflow'
    ),
    Feature.new(
      key: 'dashboard',
      eyebrow: 'Owner’s dashboard',
      title: 'Know how the night is going, even when you are not there',
      blurb: 'Open or closed, busy tables, what the kitchen is working on, who is on shift and today’s sales by hour. It opens in a browser, so you can check it from anywhere.',
      cta: 'See what you can ask',
      anchor: '#faq'
    )
  ].freeze

  def food_features
    FOOD_FEATURES
  end

  # The two small tiles beside the floor screen. Both restate claims the FAQ
  # below also makes, so the bento adds no promise the FAQ JSON-LD lacks.
  FOOD_FEATURE_HIGHLIGHTS = [
    Highlight.new(
      key: 'delivery',
      figure: '4 digits',
      label: 'of the phone number bring a delivery customer back',
      note: 'Name and address fill in. A new customer is saved on their first order.'
    ),
    Highlight.new(
      key: 'record',
      figure: nil,
      label: 'Nothing leaves the bill without a record',
      note: 'A dish the kitchen already has can only be voided by someone allowed to, with a reason. Every void, cancellation and discount is in the reports.'
    )
  ].freeze

  def food_feature_highlights
    FOOD_FEATURE_HIGHLIGHTS
  end

  # --- Workflow diagram ----------------------------------------------------
  #
  # The stations around the restaurant rather than third-party apps: on this
  # page the ring is the floor, the kitchen and the counter all feeding one
  # system. Keys are drawn by home/_station_icon.
  FOOD_TOOLS = [
    Tool.new(key: 'floor',   name: 'Floor & tables',   hue: '#2b71f5'),
    Tool.new(key: 'printer', name: 'Kitchen printer',  hue: '#f59e0b'),
    Tool.new(key: 'kds',     name: 'Kitchen screen',   hue: '#ef4444'),
    Tool.new(key: 'counter', name: 'Cash counter',     hue: '#10b981'),
    Tool.new(key: 'rider',   name: 'Delivery rider',   hue: '#8b5cf6'),
    Tool.new(key: 'owner',   name: 'Owner’s dashboard', hue: '#0ea5e9')
  ].freeze

  def food_tools
    FOOD_TOOLS
  end

  # The brochure's five steps, from opening to the night's report.
  FOOD_STAGES = [
    Stage.new(
      number: '01',
      title: 'Open',
      what: 'Tap Open when the day starts, or just take the first order and the restaurant opens itself. Every order until you close belongs to that business day, including the ones after midnight.',
      duration: 'One tap, or none',
      artifact: 'A business day, with order numbers starting again at #1',
      tools: %w[owner floor]
    ),
    Stage.new(
      number: '02',
      title: 'Take the order',
      what: 'Tap a free table, or start a takeaway or delivery. Add dishes with a note such as “no onions”. For a delivery, four digits of the phone number bring up the saved customer and address.',
      duration: 'A few taps',
      artifact: 'An open order with the hall’s service charge and the table’s discount already applied',
      tools: %w[floor rider]
    ),
    Stage.new(
      number: '03',
      title: 'Kitchen',
      what: 'Send to kitchen prints a kitchen ticket (KOT) and puts it on the kitchen screen, oldest first. Dishes ordered later go out as KOT 2 with only the new items, so nothing is cooked twice.',
      duration: 'On the kitchen screen within 10 seconds',
      artifact: 'A printed ticket, with every dish moving Preparing, Ready, Served',
      tools: %w[printer kds]
    ),
    Stage.new(
      number: '04',
      title: 'Bill',
      what: 'Pay takes cash, bank or wallet, with quick-amount buttons and the change worked out. The bill becomes a normal sale: stock goes down, cash or bank goes up, the customer’s account updates, and the table is free again.',
      duration: 'One step, saved completely or not at all',
      artifact: 'A printed receipt, and a sale already in your books',
      tools: %w[counter rider]
    ),
    Stage.new(
      number: '05',
      title: 'Report',
      what: 'Close once every order is paid or cancelled. Sales, best dishes, waiters, payments, tables and every cancellation, void and discount are there for that night, compared with the period before.',
      duration: 'Ready the moment you close',
      artifact: 'The night’s numbers, with nothing gone missing unrecorded',
      tools: %w[owner counter]
    )
  ].freeze

  def food_stages
    FOOD_STAGES
  end

  # --- Everything included -------------------------------------------------
  #
  # The brochure's "Everything included" list, word for word where possible.
  FOOD_INCLUDED = [
    'Dine-in, takeaway and delivery',
    'Live floor: free and busy tables, with timers',
    'Dining areas with their own service charge',
    'Move or merge tables',
    'Kitchen tickets on 80 mm or 58 mm printers',
    'Kitchen display screen',
    'Discounts and service charge',
    'Change worked out for cash payments',
    'Customer lookup by phone number',
    'Staff check-in and hours',
    'Reports: sales, dishes, waiters, payments, tables, losses',
    'Runs in the browser, nothing to install'
  ].freeze

  def food_included
    FOOD_INCLUDED
  end

  # --- FAQ -----------------------------------------------------------------
  #
  # As on the POS page, each answer restates its subject so it still reads
  # correctly when quoted alone out of the FAQPage schema.
  FOOD_FAQS = [
    FaqItem.new(
      question: 'What equipment does a restaurant need?',
      answer: 'The MunshiOnClick Restaurant system runs in a web browser on the computer, tablet or phone a restaurant already has, so nothing needs to be installed. Kitchen tickets and receipts print on a standard 80 mm or 58 mm thermal printer, and they print separately, so tickets can go to a kitchen printer and bills to the counter printer. A screen in the kitchen for the kitchen display is optional.'
    ),
    FaqItem.new(
      question: 'How do orders get to the kitchen?',
      answer: 'In MunshiOnClick Restaurant, pressing Send to kitchen prints a Kitchen Order Ticket (KOT) with every dish and its notes, and adds it to the kitchen screen, which lists tickets oldest first and refreshes itself every 10 seconds. When guests order more, the new dishes go out on KOT 2 on their own, so nothing is cooked twice. Cooks mark each dish Preparing, Ready and Served with a tap.'
    ),
    FaqItem.new(
      question: 'How do delivery orders work?',
      answer: 'For a delivery order in MunshiOnClick Restaurant, typing four digits of the phone number or part of the name brings up the saved customer with their address, and a new customer is saved automatically on their first order. Each delivery carries the restaurant’s standard delivery charge, which the cashier can change, and is marked cash on delivery or paid in advance. A slip prints for the rider together with the kitchen ticket.'
    ),
    FaqItem.new(
      question: 'Do restaurant bills show up in our accounts?',
      answer: 'Every bill taken in MunshiOnClick Restaurant becomes a normal sale invoice in the same step: the stock of each dish goes down, the payment is added to cash or the chosen bank account, and the customer’s account is updated. The bill is saved completely or not at all, so a half-finished sale can never be left behind. Restaurant sales therefore appear in the usual sales reports, ledgers and accounts with no extra entry.'
    ),
    FaqItem.new(
      question: 'Can staff remove dishes or give discounts without the owner knowing?',
      answer: 'In MunshiOnClick Restaurant, a dish that has not reached the kitchen can be removed freely, but a dish the kitchen already has can only be voided by a user with permission, who must give a reason. Every void, cancelled order and discount is recorded with who did it and when, and appears in the Cancelled & removed report. Permissions are set per user, so waiters and cashiers can take orders without being able to cancel them.'
    ),
    FaqItem.new(
      question: 'We stay open past midnight. Which day do late orders count on?',
      answer: 'MunshiOnClick Restaurant counts every order on the business day the restaurant was opened, so a night that opens at 5 PM on Monday and closes at 2 AM counts entirely as Monday in the reports. Order numbers continue through midnight and restart at 1 on the next opening. If the restaurant is closed by mistake, it can be reopened within 30 minutes.'
    ),
    FaqItem.new(
      question: 'What reports does the owner get?',
      answer: 'MunshiOnClick Restaurant reports cover sales by day, every bill, dishes sold, orders and sales per waiter, payments by account, table use, cancelled and removed items, and staff hours, for today, yesterday, the last 7 or 30 days, a month, any dates, or a single night from open to close. Each report compares the figures with the period just before. The live dashboard uses the same calculations, so its numbers always match the reports.'
    ),
    FaqItem.new(
      question: 'How do we get started, and what does it cost?',
      answer: 'Getting started with MunshiOnClick Restaurant begins with a free 15-minute demo on the restaurant’s own counter, with its own menu. After that, the restaurant sends its menu and the MunshiOnClick team sets up the dishes, halls and tables and trains the staff; waiters usually pick it up within a day or two, because taking an order is just tapping a table and its dishes. The price is a package based on the number of branches and users, quoted after the demo.'
    )
  ].freeze

  def food_faqs
    FOOD_FAQS
  end
end
