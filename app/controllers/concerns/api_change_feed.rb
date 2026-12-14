# frozen_string_literal: true

# "What changed since" paging for the API feeds (notes, follow-ups, WhatsApp
# messages), the same scheme as GET /api/leads:
#
#   ?updated_since=2026-11-26T09:00:00+05:00   rows changed at or after then
#   ?cursor=...                                the rows after the last page
#   (neither)                                  every row, from the oldest
#
# Oldest change first (updated_at, then id). Each page answers next_cursor and
# has_more; keep polling with the last next_cursor and nothing is skipped or
# repeated. The cursor is the database's own time string, so no time zone
# conversion can shift it.
module ApiChangeFeed
  extend ActiveSupport::Concern

  FEED_DEFAULT_PER_PAGE = 100
  FEED_MAX_PER_PAGE = 500
  FEED_CURSOR_FORMAT = /\A\d{4}-\d{2}-\d{2} \d{2}:\d{2}:\d{2}\.\d{6}\|\d+\z/

  private

  # => [rows, next_cursor, has_more], or nil after rendering a 400.
  # table: the table scope reads, for its updated_at and id.
  def change_feed_page(scope, table:)
    per_page = params[:per_page].to_i
    per_page = FEED_DEFAULT_PER_PAGE if per_page <= 0
    per_page = [per_page, FEED_MAX_PER_PAGE].min

    updated = "#{table}.updated_at"
    scope = scope.select("#{table}.*, DATE_FORMAT(#{updated}, '%Y-%m-%d %H:%i:%s.%f') AS sync_key")

    if params[:cursor].present?
      changed_at, last_id = decode_feed_cursor(params[:cursor])
      unless changed_at
        render json: { message: 'Invalid cursor.' }, status: :bad_request
        return
      end

      scope = scope.where("#{updated} > :t OR (#{updated} = :t AND #{table}.id > :id)", t: changed_at, id: last_id)
    elsif params[:updated_since].present?
      since = parse_feed_time(params[:updated_since])
      unless since
        render json: { message: 'updated_since must be an ISO 8601 time.' }, status: :bad_request
        return
      end

      scope = scope.where("#{updated} >= ?", since)
    end

    rows = scope.reorder(Arel.sql("#{updated} ASC, #{table}.id ASC")).limit(per_page + 1).to_a
    has_more = rows.size > per_page
    rows = rows.first(per_page)
    next_cursor = rows.any? ? encode_feed_cursor(rows.last) : params[:cursor].presence
    [rows, next_cursor, has_more]
  end

  def feed_requested?
    params[:updated_since].present? || params[:cursor].present?
  end

  def encode_feed_cursor(row)
    Base64.urlsafe_encode64("#{row.sync_key}|#{row.id}", padding: false)
  end

  def decode_feed_cursor(raw)
    decoded = Base64.urlsafe_decode64(raw.to_s)
    return nil unless decoded.match?(FEED_CURSOR_FORMAT)

    changed_at, id = decoded.split('|')
    [changed_at, id.to_i]
  rescue ArgumentError
    nil
  end

  def parse_feed_time(raw)
    Time.zone.iso8601(raw.to_s)
  rescue ArgumentError
    nil
  end
end
