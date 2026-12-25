# frozen_string_literal: true

# Content for moc-taxi's landing page (home/index): MunshiOnClick Taxi, for
# companies that move Umrah pilgrims between airports, hotels and Ziyarat.
#
# Written for the owner or the person at the booking desk. Their day is
# messages from travel companies and passengers on WhatsApp, a booking with
# several routes on different days, a driver for each one, and a bill to each
# travel company in riyals.
#
# Every claim here describes a screen that exists in this app: the booking
# list and its routes (taxi/purchase_sale_details), Company Bill, the WhatsApp
# inbox (whatsapp_chats) and its settings (whatsapp_connections), Maintenance,
# leads, staff attendance and salaries, and the ledgers.
#
# Deliberately absent: prices and testimonials (none published for taxi), and
# WhatsApp voice calls (they need the wa_voice service, which is set up per
# server and not yet tried on a real call).
#
# The page and its FAQPage JSON-LD both read these methods, so the visible
# answers and the structured data cannot drift. The Structs are
# LandingContentHelper's, shared with the shared partials.
module TaxiLandingContentHelper
  Feature   = LandingContentHelper::Feature
  Highlight = LandingContentHelper::Highlight
  Stage     = LandingContentHelper::Stage
  Tool      = LandingContentHelper::Tool
  FaqItem   = LandingContentHelper::FaqItem

  TAXI_DEMO_MESSAGE = 'Hi, I would like a free demo of MunshiOnClick Taxi for our transport company.'

  def taxi_demo_href
    landing_demo_href(TAXI_DEMO_MESSAGE)
  end

  # --- Feature bento -------------------------------------------------------
  TAXI_FEATURES = [
    Feature.new(
      key: 'bookings',
      eyebrow: 'Bookings',
      title: 'One booking, every route on it',
      blurb: 'Airport to Makkah, Makkah to Madinah, Ziyarat, and back. Each route has its own date, time, vehicle and fare, under one passenger and one booking number.',
      cta: 'Follow a booking through',
      anchor: '#workflow'
    ),
    Feature.new(
      key: 'whatsapp',
      eyebrow: 'WhatsApp inbox',
      title: 'Your company’s WhatsApp, answered by the whole team',
      blurb: 'Link your number by QR code and its chats open inside the app. Reply with text, voice notes, photos or a saved answer, schedule a message for later, and see who on your team replied.',
      cta: 'Read how WhatsApp works',
      anchor: '#faq'
    ),
    Feature.new(
      key: 'bill',
      eyebrow: 'Company bill',
      title: 'Bill a travel company in one PDF',
      blurb: 'Tick the bookings and print one bill: each passenger, trips, vehicles, and what is paid or still unpaid, in riyals and in rupees at the rate you type.',
      cta: 'See how billing works',
      anchor: '#faq'
    ),
    Feature.new(
      key: 'fleet',
      eyebrow: 'Maintenance',
      title: 'What every vehicle has cost you',
      blurb: 'Record the work done, the kilometres and a photo against the vehicle. Pay for it from an account and the payment is posted for you.',
      cta: 'See what is included',
      anchor: '#included'
    )
  ].freeze

  def taxi_features
    TAXI_FEATURES
  end

  TAXI_FEATURE_HIGHLIGHTS = [
    Highlight.new(
      key: 'alert',
      figure: '4 hours',
      label: 'Before a pickup, unassigned routes stand out',
      note: 'A route that leaves within four hours and is not marked assigned is flagged on the booking list until someone deals with it.'
    ),
    Highlight.new(
      key: 'confirm',
      figure: nil,
      label: 'Trip details to the passenger in one click',
      note: 'WhatsApp opens with the booking number, date, time, route, vehicle, flight and hotel already written. You press send.'
    )
  ].freeze

  def taxi_feature_highlights
    TAXI_FEATURE_HIGHLIGHTS
  end

  # --- Workflow diagram ----------------------------------------------------
  #
  # Who and what a booking passes through. Keys are drawn by home/_taxi_icon.
  TAXI_TOOLS = [
    Tool.new(key: 'whatsapp',  name: 'WhatsApp',         hue: '#1fa855'),
    Tool.new(key: 'agent',     name: 'Travel companies', hue: '#8b5cf6'),
    Tool.new(key: 'desk',      name: 'Booking desk',     hue: '#2b71f5'),
    Tool.new(key: 'vehicle',   name: 'Vehicles',         hue: '#f59e0b'),
    Tool.new(key: 'passenger', name: 'Passengers',       hue: '#ef4444'),
    Tool.new(key: 'accounts',  name: 'Accounts',         hue: '#0f766e')
  ].freeze

  def taxi_tools
    TAXI_TOOLS
  end

  TAXI_STAGES = [
    Stage.new(
      number: '01',
      title: 'Enquiry',
      what: 'A travel company or passenger messages your WhatsApp number. The chat opens in the shared inbox, and a number you have not seen before can become a lead by itself.',
      duration: 'As the message arrives',
      artifact: 'A chat your whole team can see, and a lead to follow up',
      tools: %w[whatsapp agent passenger]
    ),
    Stage.new(
      number: '02',
      title: 'Book',
      what: 'One entry holds the travel company, the passenger, their mobile, booking reference, arrival flight and Makkah hotel, then a line for each route with its date, time, vehicle and fare.',
      duration: 'Once per booking',
      artifact: 'A booking with every route on it',
      tools: %w[desk agent]
    ),
    Stage.new(
      number: '03',
      title: 'Confirm',
      what: 'The WhatsApp button on a booking writes the trip details for you, route by route, and opens the passenger’s chat with the message ready to send.',
      duration: 'Before the first trip',
      artifact: 'The passenger has the date, time, route and vehicle',
      tools: %w[whatsapp passenger desk]
    ),
    Stage.new(
      number: '04',
      title: 'Assign',
      what: 'Mark each route once a driver has it. Anything leaving within four hours that nobody has marked is flagged on the list.',
      duration: 'Before every pickup',
      artifact: 'A list that shows which pickups still need a driver',
      tools: %w[vehicle desk]
    ),
    Stage.new(
      number: '05',
      title: 'Collect',
      what: 'Record a deposit against the booking it belongs to. The remaining amount drops on the booking, and the entry goes on the travel company’s ledger.',
      duration: 'When money comes in',
      artifact: 'Each booking shown as pending, settled or overpaid',
      tools: %w[agent accounts]
    ),
    Stage.new(
      number: '06',
      title: 'Bill',
      what: 'Tick a company’s bookings and print one Company Bill in riyals, with rupees beside it at your rate. The same list downloads as a CSV, by voucher date or by tour date.',
      duration: 'Whenever you settle up',
      artifact: 'One bill with the total, received and remaining',
      tools: %w[accounts agent desk]
    )
  ].freeze

  def taxi_stages
    TAXI_STAGES
  end

  # --- Everything included -------------------------------------------------
  TAXI_INCLUDED = [
    'Bookings with any number of routes',
    'Search by passenger, mobile, route or tour date',
    'Invoices with or without prices',
    'Company bill in SAR, with PKR at your rate',
    'CSV by voucher date or by tour date',
    'Shared WhatsApp inbox, up to 10 numbers',
    'Saved replies, scheduled messages and voice notes',
    'A welcome message for first-time chats',
    'New WhatsApp numbers saved as leads',
    'Ledgers and receipts sent as PDFs on WhatsApp',
    'Leads, follow-ups and call logs',
    'Vehicle maintenance with kilometres and photos',
    'Staff attendance, salaries and advances',
    'Expenses, accounts and profit reports'
  ].freeze

  def taxi_included
    TAXI_INCLUDED
  end

  # --- FAQ -----------------------------------------------------------------
  TAXI_FAQS = [
    FaqItem.new(
      question: 'Can several people answer our WhatsApp number?',
      answer: 'Yes. Link the number to MunshiOnClick Taxi by scanning a QR code, the same way as WhatsApp Web, and its chats open in a shared inbox. You decide who sees them: assign people to a number, or let everyone see every chat. Messages sent from the inbox show which team member sent them, and the phone keeps working as usual.'
    ),
    FaqItem.new(
      question: 'Can we use more than one WhatsApp number?',
      answer: 'A company can link up to 10 numbers in MunshiOnClick Taxi, for example one for bookings and one for accounts. Each number can have its own people, and one is the default for everyone else. Managers can read all the numbers together in one list.'
    ),
    FaqItem.new(
      question: 'Can a new WhatsApp enquiry become a lead by itself?',
      answer: 'Yes, if you turn it on. When someone who is not in your records messages you for the first time, MunshiOnClick Taxi can save them as a lead with their name and number, and can send your welcome message. You can also leave it off, or keep a button so your team decides chat by chat.'
    ),
    FaqItem.new(
      question: 'Can we send bulk messages on WhatsApp?',
      answer: 'No. The inbox in MunshiOnClick Taxi is for real conversations: replies, trip details, ledgers and receipts, sent one chat at a time. WhatsApp blocks numbers that send in bulk, and losing your booking number would cost far more than a campaign brings in.'
    ),
    FaqItem.new(
      question: 'How are bookings with several routes handled?',
      answer: 'One booking in MunshiOnClick Taxi holds as many routes as the trip needs. Each route has its own date, time, vehicle and fare, and can be marked assigned by itself. You can search by tour date to see only the trips running on those days, and download that list as a CSV.'
    ),
    FaqItem.new(
      question: 'Can we bill in riyals and show rupees?',
      answer: 'Bookings are priced in Saudi riyals. When you print a Company Bill or download the CSV, type the SAR to PKR rate you agreed and MunshiOnClick Taxi shows the rupee amount beside each riyal amount, with both totals. Leave the rate empty and the bill is in riyals only.'
    ),
    FaqItem.new(
      question: 'How do we know what a travel company still owes?',
      answer: 'Every booking shows its total, discount, paid and remaining amounts, and is marked pending, settled or overpaid. Deposits recorded against a booking also go on that company’s ledger in MunshiOnClick Taxi, and the ledger can be sent to them on WhatsApp as a PDF.'
    ),
    FaqItem.new(
      question: 'Do we need to install anything, and how do we start?',
      answer: 'MunshiOnClick Taxi runs in a web browser on a computer, tablet or phone. Each person gets their own login, with permissions set per screen. To start, book a free demo over WhatsApp and the MunshiOnClick team will show it with bookings and routes like yours.'
    )
  ].freeze

  def taxi_faqs
    TAXI_FAQS
  end
end
