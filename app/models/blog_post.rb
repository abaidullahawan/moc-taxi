# frozen_string_literal: true

# A post on the public product sites' blog (/blogs, BlogsController), written
# by developers under Developer Tools → Blog posts (BlogPostsController).
#
# site: which product site shows it --
#   all   every site
#   pos   shop.munshionclick.com (the POS page, and any other landing host)
#   crm   crm.munshionclick.com
#   food  food.munshionclick.com
# matched against HomeController::PRODUCT_LANDING_PAGES by .site_for_host.
#
# status: draft (developers only, through ?preview=1) or published. A
# published post with published_at in the future stays hidden until then.
#
# body is the simple Markdown BlogMarkdown renders: headings, lists, links,
# images, quotes, code. Raw HTML is shown as text, never run.
#
# Central database, over utf8mb4 like WhatsappMessage: database.yml connects
# as 3-byte utf8, which rejects every emoji.
class BlogPost < ApplicationRecord
  establish_connection(
    ActiveRecord::Base.configurations.configs_for(env_name: Rails.env, name: 'primary')
                      .configuration_hash.merge(encoding: 'utf8mb4', collation: 'utf8mb4_unicode_ci')
  )

  SITES = {
    'all' => 'All sites',
    'pos' => 'Shop (POS) — shop.munshionclick.com',
    'crm' => 'CRM — crm.munshionclick.com',
    'food' => 'Restaurant — food.munshionclick.com'
  }.freeze
  STATUSES = %w[draft published].freeze
  WORDS_PER_MINUTE = 200

  validates :title, presence: true, length: { maximum: 150 }
  validates :slug, presence: true, length: { maximum: 160 }, uniqueness: { case_sensitive: false },
                   format: { with: /\A[a-z0-9]+(?:-[a-z0-9]+)*\z/, message: 'may only have lowercase letters, numbers and dashes' }
  validates :excerpt, length: { maximum: 300 }
  validates :body, presence: true, length: { maximum: 200_000 }
  validates :cover_image_url, length: { maximum: 500 },
                              format: { with: %r{\A(https?://|/)\S+\z}, message: 'must be a web address (https://…) or an uploaded image' },
                              allow_blank: true
  validates :site, inclusion: { in: SITES.keys }
  validates :status, inclusion: { in: STATUSES }

  normalizes :title, with: ->(v) { v.to_s.squish }
  normalizes :excerpt, with: ->(v) { v.to_s.squish.presence }
  normalizes :slug, with: ->(v) { v.to_s.strip.downcase }
  normalizes :cover_image_url, with: ->(v) { v.to_s.strip.presence }
  normalizes :body, with: ->(v) { v.to_s.gsub("\r\n", "\n") }

  before_validation :fill_slug
  before_save :stamp_published_at
  # The landing pages' "Blog" link (ProductLandingHelper#landing_blog?).
  after_commit { %w[pos crm food].each { |site| Rails.cache.delete("landing-blog/#{site}") } }

  scope :newest_first, -> { order(Arel.sql('COALESCE(published_at, created_at) DESC'), id: :desc) }
  scope :live, -> { where(status: 'published').where(published_at: ..Time.current) }
  scope :for_site, ->(site) { where(site: ['all', site.to_s]) }

  # The blog a host shows: 'crm' / 'food' on those sites, else the POS one.
  def self.site_for_host(host)
    HomeController::PRODUCT_LANDING_PAGES[host.to_s] || 'pos'
  end

  def published?
    status == 'published'
  end

  def live?
    published? && published_at.present? && published_at <= Time.current
  end

  def scheduled?
    published? && published_at.present? && published_at > Time.current
  end

  def html
    BlogMarkdown.render(body)
  end

  # The summary on cards and in meta tags: the excerpt, else the start of the
  # text.
  def summary(limit = 180)
    (excerpt.presence || BlogMarkdown.plain_text(body)).truncate(limit, separator: ' ')
  end

  def reading_minutes
    [(BlogMarkdown.plain_text(body).split.size / WORDS_PER_MINUTE.to_f).ceil, 1].max
  end

  private

  # A new post's address comes from its title; "-2", "-3" … if it is taken.
  def fill_slug
    return if slug.present?

    base = title.to_s.parameterize.first(150).sub(/-+\z/, '').presence || 'post'
    candidate = base
    n = 1
    candidate = "#{base}-#{n += 1}" while self.class.where.not(id: id).exists?(slug: candidate)
    self.slug = candidate
  end

  def stamp_published_at
    self.published_at ||= Time.current if published?
  end
end
