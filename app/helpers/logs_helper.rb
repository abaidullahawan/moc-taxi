# frozen_string_literal: true

module LogsHelper
  # PaperTrail stores object_changes as YAML. Under Psych 4 (Ruby 3.1+)
  # `YAML.load` is safe_load, so any changeset containing a Time - which is
  # every one with a created_at/updated_at - raises Psych::DisallowedClass.
  # PaperTrail 11.1's own Version#changeset swallows that and returns {}, and
  # the log views' `rescue nil` fallback hit the same wall, so every row on the
  # Logs tab rendered "No changes".
  YAML_PERMITTED_CLASSES = [
    Time, Date, DateTime, Symbol, BigDecimal,
    ActiveSupport::TimeWithZone, ActiveSupport::TimeZone,
    ActiveSupport::HashWithIndifferentAccess
  ].freeze

  # => { "name" => [before, after], ... }
  def log_changeset(log)
    return {} if log.blank?

    changeset = log.changeset
    return changeset if changeset.present?

    raw = log.object_changes
    return {} if raw.blank?

    parsed = YAML.safe_load(raw, permitted_classes: YAML_PERMITTED_CLASSES, aliases: true)
    parsed.is_a?(Hash) ? parsed : {}
  rescue StandardError => e
    Rails.logger.debug { "log_changeset failed for version ##{log.id}: #{e.class} - #{e.message}" }
    {}
  end

  # The record's attributes BEFORE this version's change, as a plain Hash —
  # what `version.reify` would have built, without the model. `reify` goes
  # through the same Psych 4 safe_load and RAISES (it does not swallow like
  # #changeset) on any object holding a Time, so a view calling it 500s as soon
  # as the record has one update version. {} for a create (object is nil).
  def log_object(log)
    raw = log&.object
    return {} if raw.blank?

    parsed = YAML.safe_load(raw, permitted_classes: YAML_PERMITTED_CLASSES, aliases: true)
    parsed.is_a?(Hash) ? parsed : {}
  rescue StandardError => e
    Rails.logger.debug { "log_object failed for version ##{log.id}: #{e.class} - #{e.message}" }
    {}
  end
end
