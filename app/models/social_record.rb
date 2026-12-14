# frozen_string_literal: true

# Base of the Messenger / Instagram inbox tables (SocialPage,
# SocialConversation, SocialMessage): the central database, over utf8mb4.
#
# database.yml connects as 3-byte utf8, which rejects every emoji with
# "Incorrect string value" (see WhatsappMessage). One pool for all three
# tables, so nothing else's encoding changes, and the webhook never touches a
# tenant database (switching those is process-wide).
class SocialRecord < ApplicationRecord
  self.abstract_class = true

  establish_connection(
    ActiveRecord::Base.configurations.configs_for(env_name: Rails.env, name: 'primary')
                      .configuration_hash.merge(encoding: 'utf8mb4', collation: 'utf8mb4_unicode_ci')
  )
end
