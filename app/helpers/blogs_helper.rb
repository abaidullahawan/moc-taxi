# frozen_string_literal: true

# Wording and bits shared by the public blog (blogs/*) and the developers'
# editor (blog_posts/*).
module BlogsHelper
  BLOG_SITES = {
    'pos' => { name: 'MunshiOnClick Blog',
               intro: 'Practical guides on running a shop in Pakistan — billing, stock, accounts and getting paid on time.' },
    'crm' => { name: 'MunshiOnClick CRM Blog',
               intro: 'How real estate teams, builders and dealers turn more of their paid leads into deals.' },
    'food' => { name: 'MunshiOnClick Restaurant Blog',
                intro: 'Running a restaurant that runs smoothly — tables, kitchen, delivery and the numbers behind them.' }
  }.freeze

  def blog_site_name(site)
    BLOG_SITES.dig(site, :name) || BLOG_SITES['pos'][:name]
  end

  def blog_site_intro(site)
    BLOG_SITES.dig(site, :intro) || BLOG_SITES['pos'][:intro]
  end

  def blog_date(post)
    (post.published_at || post.created_at).strftime('%-d %B %Y')
  end

  # An absolute address for og:image / JSON-LD: uploads are site-relative.
  def blog_absolute_url(url)
    return if url.blank?

    url.start_with?('/') ? "#{request.base_url}#{url}" : url
  end

  # Badge text for the editor's list.
  def blog_status_label(post)
    if post.scheduled? then ['Scheduled', 'crm-badge--accent']
    elsif post.live? then ['Published', 'crm-badge--success']
    else ['Draft', '']
    end
  end
end
