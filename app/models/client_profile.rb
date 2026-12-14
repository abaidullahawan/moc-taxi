# frozen_string_literal: true

# A business we are the tech partner of, shown on the public product sites at
# /clients (ClientsController) and written by developers under Developer Tools
# → Client profiles (ClientProfilesController).
#
# site: which product site lists it -- all / pos / crm / food, matched to the
#   host the same way as the blog (BlogPost.site_for_host).
# status: draft (developers only, through ?preview=1) or published.
# featured + position: the order on /clients -- featured first, then by
#   position (lower first), then by name.
# social_links: { platform => address } for the SOCIAL_PLATFORMS that are
#   filled in; the pages show only those, as icons.
# location: the address as written; map_url an optional Google Maps link. With
#   no map_url the location itself is searched on Google Maps.
# body: the story, in BlogMarkdown (raw HTML is shown as text, never run).
#
# Central database over utf8mb4, like BlogPost.
class ClientProfile < ApplicationRecord
  establish_connection(
    ActiveRecord::Base.configurations.configs_for(env_name: Rails.env, name: 'primary')
                      .configuration_hash.merge(encoding: 'utf8mb4', collation: 'utf8mb4_unicode_ci')
  )

  SITES = BlogPost::SITES
  STATUSES = %w[draft published].freeze
  # In the order the icons appear.
  SOCIAL_PLATFORMS = {
    'facebook' => 'Facebook',
    'instagram' => 'Instagram',
    'linkedin' => 'LinkedIn',
    'x' => 'X (Twitter)',
    'youtube' => 'YouTube',
    'tiktok' => 'TikTok',
    'whatsapp' => 'WhatsApp'
  }.freeze
  URL = %r{\A(https?://|/)\S+\z}

  validates :name, presence: true, length: { maximum: 120 }
  validates :slug, presence: true, length: { maximum: 160 }, uniqueness: { case_sensitive: false },
                   format: { with: /\A[a-z0-9]+(?:-[a-z0-9]+)*\z/, message: 'may only have lowercase letters, numbers and dashes' }
  validates :tagline, length: { maximum: 160 }
  validates :industry, length: { maximum: 80 }
  validates :summary, length: { maximum: 300 }
  validates :body, length: { maximum: 200_000 }
  validates :location, length: { maximum: 200 }
  validates :services, length: { maximum: 300 }
  validates :quote, length: { maximum: 600 }
  validates :quote_name, :quote_role, length: { maximum: 80 }
  validates :logo_url, :cover_image_url, length: { maximum: 500 },
                                         format: { with: URL, message: 'must be a web address (https://…) or an uploaded image' },
                                         allow_blank: true
  validates :website_url, :map_url, length: { maximum: 500 },
                                    format: { with: %r{\Ahttps?://\S+\z}, message: 'must be a web address (https://…)' },
                                    allow_blank: true
  validates :site, inclusion: { in: SITES.keys }
  validates :status, inclusion: { in: STATUSES }
  validate :social_links_are_addresses

  normalizes :name, :tagline, :industry, :location, with: ->(v) { v.to_s.squish.presence }
  normalizes :summary, :quote, :quote_name, :quote_role, with: ->(v) { v.to_s.squish.presence }
  normalizes :slug, with: ->(v) { v.to_s.strip.downcase }
  normalizes :logo_url, :cover_image_url, with: ->(v) { v.to_s.strip.presence }
  normalizes :website_url, :map_url, with: ->(v) { with_scheme(v) }
  normalizes :body, with: ->(v) { v.to_s.gsub("\r\n", "\n").presence }
  # "POS, Stock ,  WhatsApp" -> "POS, Stock, WhatsApp"
  normalizes :services, with: ->(v) { v.to_s.split(',').map(&:squish).reject(&:blank?).uniq.join(', ').presence }

  before_validation :fill_slug
  # The landing pages' "Clients" link (ProductLandingHelper#landing_clients?).
  after_commit { %w[pos crm food].each { |site| Rails.cache.delete("landing-clients/#{site}") } }

  scope :live, -> { where(status: 'published') }
  scope :for_site, ->(site) { where(site: ['all', site.to_s]) }
  scope :in_order, -> { order(featured: :desc, position: :asc, name: :asc) }

  # "facebook.com/x" -> "https://facebook.com/x"; blank -> nil.
  def self.with_scheme(value)
    v = value.to_s.strip
    return if v.blank?

    v.match?(%r{\A[a-z][a-z0-9+.-]*://}i) || v.start_with?('/') ? v : "https://#{v}"
  end

  def published?
    status == 'published'
  end
  alias live? published?

  # Only the platforms with an address, in SOCIAL_PLATFORMS order:
  # [['facebook', 'https://…'], …]
  def social_links_list
    links = social_links.is_a?(Hash) ? social_links : {}
    SOCIAL_PLATFORMS.keys.filter_map { |key| [key, links[key]] if links[key].present? }
  end

  # The editor's fields arrive as { platform => text }. Empty ones are dropped,
  # unknown platforms ignored, a bare domain gets https://, and a WhatsApp
  # phone number becomes its wa.me link.
  def social_links=(value)
    value = value.to_unsafe_h if value.respond_to?(:to_unsafe_h)
    value = {} unless value.is_a?(Hash)
    cleaned = SOCIAL_PLATFORMS.keys.each_with_object({}) do |key, out|
      text = value[key] || value[key.to_sym]
      text = text.to_s.strip
      next if text.blank?

      out[key] = key == 'whatsapp' && text.match?(/\A\+?[\d\s()-]{7,}\z/) ? "https://wa.me/#{text.delete('^0-9')}" : self.class.with_scheme(text)
    end
    super(cleaned.presence)
  end

  def services_list
    services.to_s.split(', ')
  end

  # Where the location opens: the given map link, else a Google Maps search.
  def map_link
    map_url.presence || ("https://www.google.com/maps/search/?api=1&query=#{ERB::Util.url_encode(location)}" if location.present?)
  end

  # A map of the location, embedded on the profile page (no API key needed).
  def map_embed_url
    "https://www.google.com/maps?q=#{ERB::Util.url_encode(location)}&output=embed" if location.present?
  end

  def html
    BlogMarkdown.render(body.to_s)
  end

  # Text for cards and meta tags: the summary, else the start of the story,
  # else the tagline.
  def short_text(limit = 180)
    (summary.presence || BlogMarkdown.plain_text(body.to_s).presence || tagline.to_s).truncate(limit, separator: ' ')
  end

  def initials
    name.to_s.split.map(&:first).first(2).join.upcase
  end

  private

  def fill_slug
    return if slug.present?

    base = name.to_s.parameterize.first(150).sub(/-+\z/, '').presence || 'client'
    candidate = base
    n = 1
    candidate = "#{base}-#{n += 1}" while self.class.where.not(id: id).exists?(slug: candidate)
    self.slug = candidate
  end

  def social_links_are_addresses
    social_links_list.each do |key, url|
      next if url.length <= 500 && url.match?(%r{\Ahttps?://[^\s/]+\.\S*\z})

      errors.add(:base, "#{SOCIAL_PLATFORMS[key]} link must be a web address (https://…)")
    end
  end
end
