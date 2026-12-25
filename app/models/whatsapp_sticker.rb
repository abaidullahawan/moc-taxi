# frozen_string_literal: true

# A sticker the company can send from the WhatsApp chat dock
# (WhatsappStickerSending): made there from a picture, or saved from a chat.
# Everyone in the company shares the same set.
#
# The picture is in the row (data), which lists never load (.listed). WebP,
# as WhatsApp's own stickers are; or PNG, from a browser that cannot write
# WebP (Safari), which Evolution converts when it is sent.
#
# Central database, like WhatsappTemplate; `company` is the tenant's
# connection key.
class WhatsappSticker < ApplicationRecord
  establish_connection(
    ActiveRecord::Base.configurations.configs_for(env_name: Rails.env, name: 'primary')
                      .configuration_hash.merge(encoding: 'utf8mb4', collation: 'utf8mb4_unicode_ci')
  )

  MAX_PER_COMPANY = 100
  # WhatsApp's own are at most 100 KB, 500 KB when they move; the dock makes
  # them to fit. The rest is room for a PNG.
  MAX_BYTES = 1.megabyte
  TYPES = %w[image/webp image/png].freeze

  # Newest first, without the pictures.
  scope :listed, -> { select(column_names - %w[data]).order(id: :desc) }

  # The company's sticker with these bytes: the one it has already, or a new
  # one (check #errors). The type is read from the bytes.
  def self.keep(company, bytes, by: nil)
    bytes = bytes.to_s.b
    sha = Digest::SHA256.hexdigest(bytes)
    row = find_or_initialize_by(company: company, sha256: sha)
    return row if row.persisted?

    row.assign_attributes(data: bytes, byte_size: bytes.bytesize, created_by_id: by,
                          content_type: Marcel::MimeType.for(StringIO.new(bytes)))
    row.save
    row
  rescue ActiveRecord::RecordNotUnique
    find_by!(company: company, sha256: sha)
  end

  validate :usable_picture, :room_for_another, on: :create

  private

  def usable_picture
    if !TYPES.include?(content_type)
      errors.add(:base, 'That picture cannot be used as a sticker.')
    elsif byte_size > MAX_BYTES
      errors.add(:base, "Stickers can be at most #{MAX_BYTES / 1.megabyte} MB.")
    end
  end

  def room_for_another
    return if self.class.where(company: company).count < MAX_PER_COMPANY

    errors.add(:base, "You already have #{MAX_PER_COMPANY} stickers. Remove one first.")
  end
end
