# frozen_string_literal: true

module PrefillsTransactionDate
  extend ActiveSupport::Concern

  private

  def apply_transaction_date_to(record)
    return if params[:transaction_date].blank?
    return if record.blank?

    d = Date.iso8601(params[:transaction_date].to_s)
    return unless record.respond_to?(:created_at=)

    record.created_at = d.in_time_zone.change(hour: 12, min: 0, sec: 0)
  rescue ArgumentError, TypeError
    nil
  end
end
