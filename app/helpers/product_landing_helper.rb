# frozen_string_literal: true

# What differs between the product landing sites (Taxi, this app's own page;
# CRM on crm.munshionclick.com, Restaurant on food.munshionclick.com) outside
# each page's own content: the header button and the footer. The legal pages
# are shared by every host, so they read this too and keep the visitor on the
# product they came from.
#
# product_landing_page names the product for the current host (nil = Taxi).
module ProductLandingHelper
  # The number in the site footer. The CRM and Restaurant brochures sell a free
  # 15-minute demo booked over WhatsApp, so their buttons open a chat with it.
  DEMO_WHATSAPP = '923228545065'

  def landing_demo_href(message)
    "https://wa.me/#{DEMO_WHATSAPP}?text=#{ERB::Util.url_encode(message)}"
  end

  # cta_label / cta_href — the header's brand button, as seen from a page other
  #                        than the landing page itself (hence "/#...")
  # blurb, sections      — home/_site_footer locals
  def landing_chrome(page = product_landing_page)
    case page
    when 'crm'
      {
        cta_label: 'Book a free demo',
        cta_href: crm_demo_href,
        blurb: 'CRM for real estate, builders and dealers — every lead from ad to deal, every follow-up and every agent’s numbers in one system.',
        sections: [['Features', '#features'], ['How it works', '#workflow'], ['What’s included', '#included'], ['FAQ', '#faq']]
      }
    when 'food'
      {
        cta_label: 'Book a free demo',
        cta_href: food_demo_href,
        blurb: 'Restaurant software for Pakistan — tables, kitchen, delivery, billing and accounts in one system.',
        sections: [['Features', '#features'], ['How it works', '#workflow'], ['What’s included', '#included'], ['FAQ', '#faq']]
      }
    else
      {
        cta_label: 'Book a free demo',
        cta_href: taxi_demo_href,
        blurb: 'Software for Umrah taxi and transport companies — bookings, routes, WhatsApp, company bills and accounts in one system.',
        sections: [['Features', '#features'], ['How it works', '#workflow'], ['What’s included', '#included'], ['FAQ', '#faq']]
      }
    end
  end

  # Footer locals only, for `render "home/site_footer", **landing_footer`.
  def landing_footer(page = product_landing_page)
    landing_chrome(page).slice(:blurb, :sections)
  end

  # Whether this site's blog (/blogs, BlogsController) has a live post, for
  # the "Blog" link in the landing nav and footer. Cached for a few minutes:
  # these pages are hit by every visitor. A missing table (the migration not
  # run yet) hides the link rather than breaking the home page.
  def landing_blog?(page = product_landing_page)
    site = page || 'pos'
    Rails.cache.fetch("landing-blog/#{site}", expires_in: 5.minutes) { BlogPost.live.for_site(site).exists? }
  rescue StandardError
    false
  end

  # The same for the "Clients" link (/clients, ClientsController): shown once
  # this site lists a published client profile.
  def landing_clients?(page = product_landing_page)
    site = page || 'pos'
    Rails.cache.fetch("landing-clients/#{site}", expires_in: 5.minutes) { ClientProfile.live.for_site(site).exists? }
  rescue StandardError
    false
  end

  # The clients section on a landing page (home/_landing_clients): this site's
  # published profiles in their /clients order, at most 9 (three cards and a
  # row of logos). Not cached: the records do not Marshal (a Proc on the
  # utf8mb4 connection), and it is one indexed query on a small table. A
  # missing table hides the section.
  def landing_client_profiles(page = product_landing_page)
    ClientProfile.live.for_site(page || 'pos').in_order.limit(9).to_a
  rescue ActiveRecord::StatementInvalid
    []
  end

  # The product whose site this host is, by the same map HomeController#index
  # uses to choose the page. nil (Taxi) when there is no request, e.g. a mailer.
  def product_landing_page
    HomeController::PRODUCT_LANDING_PAGES[request&.host]
  end
end
