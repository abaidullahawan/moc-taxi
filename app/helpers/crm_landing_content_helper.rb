# frozen_string_literal: true

# Content for the CRM landing page (home/crm, served on crm.munshionclick.com).
#
# The product is the MunshiOnClick CRM: leads from Facebook and Instagram ads,
# the website, WhatsApp and walk-ins, handed to agents in lead pools and moved
# on automatically when nobody answers, with follow-ups, call logs, the
# Dangerous Zone and team performance against monthly targets. Copy is written
# for the owner of a real-estate agency, a builder or a dealer: the pain is a
# lead paid for on Facebook that nobody called, an agent who leaves with the
# client list, and no idea who is actually selling.
#
# Every claim here comes from doc/CRM_Brochure.pdf, doc/CRM_FAQ.pdf and
# doc/CRM_Sales_Pitch_Roman_Urdu.pdf. The sales kit's "only promise what the
# system does" rules apply to this page too:
#   - Facebook leads and WhatsApp need a one-time connection; never imply they
#     work with no setup.
#   - The Messenger and Instagram inbox is still in Meta's review; it is not
#     mentioned at all.
#   - No "sales go up by X%" claims.
#
# Deliberately absent, as on the restaurant page: prices (quoted after the
# demo, by users and needs) and testimonials (none collected yet).
#
# The page and its FAQPage JSON-LD both read these methods, so the visible
# answers and the structured data cannot drift.
module CrmLandingContentHelper
  Feature   = LandingContentHelper::Feature
  Highlight = LandingContentHelper::Highlight
  Stage     = LandingContentHelper::Stage
  Tool      = LandingContentHelper::Tool
  FaqItem   = LandingContentHelper::FaqItem

  CRM_DEMO_MESSAGE = 'Hi, I would like a free 15-minute demo of the MunshiOnClick CRM.'

  def crm_demo_href
    landing_demo_href(CRM_DEMO_MESSAGE)
  end

  # --- Feature bento -------------------------------------------------------
  #
  # The brochure's "screens your team will use", led by the Lead Board because
  # it is the one screen that shows the whole pipeline at once.
  CRM_FEATURES = [
    Feature.new(
      key: 'board',
      eyebrow: 'Lead Board',
      title: 'Every lead, in the column of its stage',
      blurb: 'New Lead, Attended, Follow Up, Visit, Token, Closed. Managers see where leads are piling up; agents plan the day from New Lead and Follow Up.',
      cta: 'Follow a lead from ad to deal',
      anchor: '#workflow'
    ),
    Feature.new(
      key: 'lead',
      eyebrow: 'One page per client',
      title: 'The whole story, whoever picks it up',
      blurb: 'Details, deal and client status, follow-ups, notes and calls, each with who did it and when. The leads stay with your company when an agent leaves.',
      cta: 'See how leads arrive',
      anchor: '#workflow'
    ),
    Feature.new(
      key: 'routing',
      eyebrow: 'Lead routing',
      title: 'No lead left waiting',
      blurb: 'Choose how long an agent gets, how many agents try, and your office hours. If nobody responds in time, the lead moves to the next agent on its own.',
      cta: 'Read how routing works',
      anchor: '#faq'
    ),
    Feature.new(
      key: 'performance',
      eyebrow: 'Team performance',
      title: 'See who is selling, against this month’s targets',
      blurb: 'Calls dialled and connected, visits, tokens and sales for every agent, against the targets you set, with the funnel and a ranking of the team.',
      cta: 'See what is measured',
      anchor: '#faq'
    )
  ].freeze

  def crm_features
    CRM_FEATURES
  end

  # The two small tiles beside the Lead Board. Both restate claims the FAQ
  # below makes too.
  CRM_FEATURE_HIGHLIGHTS = [
    Highlight.new(
      key: 'speed',
      figure: 'Seconds',
      label: 'from a Facebook ad form to an agent',
      note: 'No Zapier or Google Sheet in between. The agent is alerted the moment the lead is theirs.'
    ),
    Highlight.new(
      key: 'danger',
      figure: nil,
      label: 'The leads you are about to lose, on one page',
      note: 'The Dangerous Zone flags leads with no response, overdue follow-ups, open leads with nothing scheduled and tokens waiting too long.'
    )
  ].freeze

  def crm_feature_highlights
    CRM_FEATURE_HIGHLIGHTS
  end

  # --- Workflow diagram ----------------------------------------------------
  #
  # Where leads come from and where the work happens. Facebook, Instagram,
  # WhatsApp and Google Sheets are drawn as their own app icons (vendor hues);
  # the website, the agent's phone and the targets are drawn by
  # home/_crm_icon in the station style of the restaurant page.
  CRM_TOOLS = [
    Tool.new(key: 'facebook',  name: 'Facebook ads',    hue: '#1877f2'),
    Tool.new(key: 'instagram', name: 'Instagram ads',   hue: '#e1306c'),
    Tool.new(key: 'website',   name: 'Your website',    hue: '#0ea5e9'),
    Tool.new(key: 'whatsapp',  name: 'WhatsApp',        hue: '#25d366'),
    Tool.new(key: 'phone',     name: 'Agent’s phone',   hue: '#f59e0b'),
    Tool.new(key: 'targets',   name: 'Monthly targets', hue: '#8b5cf6')
  ].freeze

  def crm_tools
    CRM_TOOLS
  end

  # The brochure's six steps of a lead's journey.
  CRM_STAGES = [
    Stage.new(
      number: '01',
      title: 'Arrives',
      what: 'From a Facebook or Instagram ad form, your website, WhatsApp, or typed in for a walk-in or a reference. A number that comes in again is recognised and marked 2×, not added as a second lead.',
      duration: 'Seconds after the form is sent',
      artifact: 'A lead with its source and project, and a lead code such as SAI0012',
      tools: %w[facebook instagram website whatsapp]
    ),
    Stage.new(
      number: '02',
      title: 'Assigned',
      what: 'The lead goes to the next agent in the project’s pool, in turn or at random, and the agent is alerted straight away. If they do not respond in time, it moves to the next agent; the clock only runs during office hours.',
      duration: 'Instantly, with 5 minutes to 2 hours to respond',
      artifact: 'One named agent responsible for the lead',
      tools: %w[phone]
    ),
    Stage.new(
      number: '03',
      title: 'Called',
      what: 'The agent calls, texts or WhatsApps from the lead’s row and marks the result: Attended, Not Reachable, Power Off. With the mobile app, the call itself is logged with its direction, duration and time.',
      duration: 'One tap from the leads list',
      artifact: 'A call on record against the right lead',
      tools: %w[phone whatsapp]
    ),
    Stage.new(
      number: '04',
      title: 'Follow-up',
      what: 'The next call, visit or meeting is scheduled with a date, time and priority. Follow-ups split into missed, today and upcoming, so an agent starts the day with Today and a manager watches what was missed.',
      duration: 'Set before the call ends',
      artifact: 'A next step nobody has to remember',
      tools: %w[phone whatsapp]
    ),
    Stage.new(
      number: '05',
      title: 'Visit & token',
      what: 'The client visits the site or office, then pays a token. A lead that sits at Token for three days or more shows up in the Dangerous Zone.',
      duration: 'Tracked from visit set to visit done',
      artifact: 'A visit and a token on the agent’s record',
      tools: %w[phone targets]
    ),
    Stage.new(
      number: '06',
      title: 'Closed',
      what: 'The deal is won and counts as a sale on the agent’s monthly target. Every step before it feeds Team Performance: calls, visits, tokens and sales against target and against last month.',
      duration: 'Counted the moment it closes',
      artifact: 'A sale on the agent’s target, and a team ranking that updates itself',
      tools: %w[targets]
    )
  ].freeze

  def crm_stages
    CRM_STAGES
  end

  # --- Everything included -------------------------------------------------
  CRM_INCLUDED = [
    'Leads from Facebook and Instagram ads, website, WhatsApp and walk-ins',
    'Lead Board by stage',
    'Duplicate leads flagged',
    'Import your old leads from Excel (CSV)',
    'Lead pools: round robin or random',
    'Automatic reassignment of unanswered leads',
    'Follow-ups: today, missed, upcoming',
    'Call logs from the mobile app',
    'WhatsApp chats inside the CRM',
    'Dangerous Zone for at-risk leads',
    'Monthly KPI targets per agent',
    'Team and individual performance',
    'Owners see everything; agents see their own leads',
    'Your own statuses, sources and projects'
  ].freeze

  def crm_included
    CRM_INCLUDED
  end

  # --- FAQ -----------------------------------------------------------------
  #
  # Each answer restates its subject so it reads correctly when quoted alone.
  CRM_FAQS = [
    # Also states the purpose of the Facebook and Google sign-ins in public:
    # Google's brand verification checks this home page for exactly that, so
    # keep the sign-in purpose, the drive.file limit and the privacy policy
    # address in this answer.
    FaqItem.new(
      question: 'How do leads from our Facebook and Instagram ads get into the CRM?',
      answer: 'MunshiOnClick’s Lead Automations bring every lead submitted on a company’s Facebook or Instagram lead form into its CRM within seconds, using Meta’s official Lead Ads API, with no Zapier or spreadsheet in between. An administrator signs in with Facebook once, picks the Page and form, matches each question to a CRM field and chooses who gets the leads. Optionally, signing in with Google lets MunshiOnClick also copy each lead into a Google Sheet that the company creates or picks; MunshiOnClick can open only that sheet, never the rest of the company’s Google Drive. How this data is used is set out in the privacy policy at crm.munshionclick.com/privacy_policy.'
    ),
    FaqItem.new(
      question: 'What happens if an agent doesn’t call a lead back?',
      answer: 'In the MunshiOnClick CRM, Auto-reassign moves a lead to the next agent in its pool when the assigned agent does not respond in time. The owner chooses how long each agent gets, from 5 minutes to 2 hours, how many agents should try before the pool’s manager is alerted, and the office hours and days; the clock only runs while the office is open, so a lead that arrives at 11 PM is due the next morning. A note, a follow-up, a logged call or a status change counts as a response, but simply opening the lead does not.'
    ),
    FaqItem.new(
      question: 'Who can see which leads?',
      answer: 'In the MunshiOnClick CRM, the owner or admin sees every lead, follow-up and report in the company, a manager sees their own leads and those of the people who report to them, and an agent sees only their own leads and work. Only the owner can manage lead pools and run Auto assign. Every change to a lead, such as a new status or a new agent, is recorded with who made it and when, and the leads stay with the company when an agent leaves.'
    ),
    FaqItem.new(
      question: 'The same person filled in our form twice. Do we get two leads?',
      answer: 'When a phone number the MunshiOnClick CRM already knows comes in again, the CRM recognises it: the lead is highlighted and gets a 2× (or 3×…) badge next to the number, and tapping the badge shows every time that person got in touch and from where. Removed leads go to an Archived tab rather than being deleted, so they can be restored.'
    ),
    FaqItem.new(
      question: 'Can our agents chat with leads on WhatsApp from the CRM?',
      answer: 'The MunshiOnClick CRM links a company’s business WhatsApp numbers, up to 10 per company, after a one-time connection by the MunshiOnClick team or an administrator, and each agent can send from their own number. Every chat appears in the WhatsApp inbox as messages arrive, the WhatsApp button on the leads list opens a chat without leaving the page, and a lead’s page shows that client’s WhatsApp history. An automatic welcome message can greet anyone who messages for the first time.'
    ),
    FaqItem.new(
      question: 'How are agents’ calls recorded?',
      answer: 'When agents use the MunshiOnClick mobile app, the calls they make and receive on their phones are logged automatically with the number, direction (outgoing, incoming or missed), duration and time, and each call is matched to the right lead by phone number. Calls can also be added by hand. These logs feed Team Performance, where a qualified call is one that lasted at least a minute.'
    ),
    FaqItem.new(
      question: 'What does Team Performance measure?',
      answer: 'MunshiOnClick CRM’s Team Performance shows, for every agent and the whole team, daily time active in the CRM, leads received, leads with a follow-up scheduled, dead leads, numbers dialled, calls connected, qualified calls, visits set and done, and sales. Each figure is shown against the monthly KPI target the owner sets and against the previous period, with the conversion funnel and a ranking of the team. User Performance shows one agent against their target and the team average.'
    ),
    FaqItem.new(
      question: 'What is the Dangerous Zone?',
      answer: 'The Dangerous Zone in the MunshiOnClick CRM is a page of six warning tiles for the leads most likely to be lost: open leads older than 60 days with no site visit, leads stuck at Power Off, Not Reachable or Not Attended for 20 days or more, follow-ups more than 30 days late, open leads with nothing scheduled next, leads at the Token stage for 3 days or more, and calls and visits due today. Each tile opens the list behind it, longest-waiting first, for the whole company or one team member.'
    ),
    FaqItem.new(
      question: 'Do we need to install anything, and can we bring our old leads?',
      answer: 'The MunshiOnClick CRM runs in a web browser on a computer, tablet or phone, so nothing needs to be installed; agents can also use the mobile app for their tasks and automatic call logging. Existing leads can be imported from a spreadsheet (CSV file), for example when moving from another system or from Excel, and each lead keeps its source and project.'
    ),
    FaqItem.new(
      question: 'How do we get started, and what does it cost?',
      answer: 'Getting started with the MunshiOnClick CRM begins with a free 15-minute demo, with the CRM set up for the company’s own projects and team. Facebook lead forms and WhatsApp each need a one-time connection, which the MunshiOnClick team can do. The price is a package based on the number of users and what the company needs, quoted after the demo.'
    )
  ].freeze

  def crm_faqs
    CRM_FAQS
  end
end
