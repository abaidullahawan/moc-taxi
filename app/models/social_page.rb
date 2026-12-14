# frozen_string_literal: true

# A Facebook Page connected to one company's Messenger / Instagram inbox
# (Settings → Social inbox, SocialPagesController). Holds the Page token the
# inbox sends and syncs with, and the Instagram professional account linked
# to the Page, if any (ig_user_id: Instagram's webhooks name that account,
# not the Page).
#
# A Page belongs to one company's inbox at a time (unique page_id): Meta
# sends one webhook per Page, and it must land in exactly one inbox.
class SocialPage < SocialRecord
  belongs_to :facebook_account, optional: true
  has_many :conversations, class_name: 'SocialConversation', dependent: :destroy

  validates :company, :page_id, presence: true

  scope :for_company, ->(company) { where(company: company) }
  scope :enabled, -> { where(enabled: true) }

  def self.for_event(object, entry_id)
    return if entry_id.blank?

    scope = enabled
    object == 'instagram' ? scope.find_by(ig_user_id: entry_id.to_s) : scope.find_by(page_id: entry_id.to_s)
  end

  def page_access_token
    MetaSecret.decrypt(page_access_token_ciphertext)
  end

  def page_access_token=(raw)
    self.page_access_token_ciphertext = MetaSecret.encrypt(raw)
  end

  def instagram?
    ig_user_id.present?
  end

  # Channels this Page carries: Messenger always, Instagram when linked.
  def channels
    instagram? ? %w[messenger instagram] : %w[messenger]
  end

  # The id Meta uses for the business side of a chat on channel.
  def own_id(channel)
    channel == 'instagram' ? ig_user_id : page_id
  end

  def graph
    MetaGraph.new(page_access_token)
  end
end
