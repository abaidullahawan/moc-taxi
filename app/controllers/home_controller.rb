class HomeController < ApplicationController
  skip_before_action :authenticate_user!

  # The landing page (home/index.html.erb) is a complete HTML document with its
  # own <head> and landing_v2 stylesheet — it deliberately does not load the
  # ~1MB application.css ERP bundle. So index renders without a layout, as do
  # the legal pages, which build the same kind of document through
  # home/_legal_page. The other static pages keep the default one.
  STANDALONE_ACTIONS = %w[index privacy_policy terms_and_conditions].freeze

  layout :resolve_layout

  # Hosts allowed to see the public landing page. Everything else (staging,
  # bare IPs, tenant subdomains) goes straight to the app.
  #
  # moc-taxi's page (home/index) shows on the site's own domain, APP_HOST in
  # the server's moc-taxi.env. While that is still a bare IP address, visitors
  # go to the sign-in page as before; the landing page appears by itself once
  # APP_HOST is a domain. Signed-in users on any host skip to the dashboard.
  APP_HOST = ENV.fetch('APP_HOST', '').strip.downcase
  LANDING_HOSTS = [
    (APP_HOST unless APP_HOST.match?(/\A[\d.:]*\z/)), # not blank, not a bare IP
    'taxi.localhost',
    'localhost',
    '127.0.0.1'
  ].compact.freeze

  # Hosts that get a product's own landing page instead of the taxi one.
  # crm.munshionclick.com is also the live app host, and Google's and Meta's
  # app verification read its home page and privacy policy — home/crm keeps
  # the FAQ that states what the Facebook and Google sign-ins are for.
  #
  # The *.localhost names are for development: browsers resolve any
  # *.localhost name to 127.0.0.1, so http://crm.localhost:3000 shows the CRM
  # page.
  PRODUCT_LANDING_PAGES = {
    'crm.munshionclick.com'  => 'crm',
    'crm.localhost'          => 'crm',
    'food.munshionclick.com' => 'food',
    'food.localhost'         => 'food'
  }.freeze

  def index
    # Compare on host only: base_url includes scheme and port, so any local
    # port works and both http/https and www/apex are covered.
    page = PRODUCT_LANDING_PAGES[request.host]
    return redirect_to dashboard_path if user_signed_in? || !(page || request.host.in?(LANDING_HOSTS))

    render page if page
  end

  def about
  end

  def solutions
  end

  def contact
  end

  def testimonials
  end

  def privacy_policy
  end

  def terms_and_conditions
  end

  # Public, and given to Meta as the Lead Ads app's Privacy Policy / Terms of
  # Service URLs, so these paths must not move.
  def privacy_policy
  end

  def terms_and_conditions
  end

  def faq
  end

  def blog
  end

  private

  def resolve_layout
    action_name.in?(STANDALONE_ACTIONS) ? false : 'application'
  end
end
