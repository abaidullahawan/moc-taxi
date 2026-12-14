# A one-time "Sign in with QR" ticket, in two kinds:
#
#   scan -- made by a signed-out device on the sign-in page. Its QR carries
#           the approval link; a signed-in phone approves it, and the device
#           that made it claims it with a secret only that device holds.
#   link -- made by a signed-in device (Link a device). Born approved for that
#           user; whichever phone scans it first signs in by claiming it.
#
#   pending -> approved -> used, or pending -> denied; any ticket not yet used
#   becomes expired once expires_at passes (stored lazily, see #state).
#
# Only SHA-256 digests of the token and the secret are stored; the raw values
# exist only in the response that issues them. The short code is not enough to
# sign in on its own -- it only finds a ticket to approve, so it is kept plain.
#
# The ticket row doubles as the audit record (who approved, which device, IP,
# when); QrLogin::Audit also writes each event to the tenant's Logs page.
class QrLoginTicket < ApplicationRecord
  # Central DB, like User: the claiming device has no tenant yet.
  establish_connection Rails.env.to_sym

  TTL = 2.minutes
  KINDS = %w[scan link].freeze
  STATUSES = %w[pending approved used denied expired].freeze
  # urlsafe_base64(32) is always 43 characters.
  TOKEN_FORMAT = /\A[A-Za-z0-9_-]{43}\z/
  # Crockford base32: no I, L, O or U, so the code reads aloud and types cleanly.
  CODE_ALPHABET = '0123456789ABCDEFGHJKMNPQRSTVWXYZ'.chars.freeze

  belongs_to :user, optional: true

  validates :kind, inclusion: { in: KINDS }
  validates :status, inclusion: { in: STATUSES }

  def self.digest(raw)
    Digest::SHA256.hexdigest(raw.to_s)
  end

  def self.find_by_token(raw)
    return nil unless raw.to_s.match?(TOKEN_FORMAT)

    find_by(token_digest: digest(raw))
  end

  # "abcd efgh", "ABCD-EFGH", "abcdefgh" all find the same ticket.
  def self.find_by_short_code(raw)
    code = raw.to_s.upcase.gsub(/[^0-9A-Z]/, '').tr('ILO', '110')
    return nil unless code.length == 8

    find_by(short_code: code, kind: 'scan')
  end

  # Returns [ticket, raw_token, raw_secret].
  def self.issue_scan!(ip:, user_agent:)
    prune!
    secret = SecureRandom.urlsafe_base64(32)
    ticket, token = issue!(kind: 'scan', status: 'pending', secret_digest: digest(secret),
                           requester_ip: ip, requester_user_agent: user_agent.to_s.first(512))
    [ticket, token, secret]
  end

  # Returns [ticket, raw_token].
  def self.issue_link!(user, ip:, user_agent:)
    now = Time.current
    issue!(kind: 'link', status: 'approved', user: user, approved_at: now,
           requester_ip: ip, requester_user_agent: user_agent.to_s.first(512),
           approver_ip: ip, approver_user_agent: user_agent.to_s.first(512))
  end

  def self.issue!(attrs)
    attempts = 0
    begin
      token = SecureRandom.urlsafe_base64(32)
      code = attrs[:kind] == 'scan' ? Array.new(8) { CODE_ALPHABET.sample(random: SecureRandom) }.join : nil
      ticket = create!(attrs.merge(token_digest: digest(token), short_code: code, expires_at: TTL.from_now))
      [ticket, token]
    rescue ActiveRecord::RecordNotUnique
      attempts += 1
      retry if attempts < 3
      raise
    end
  end
  private_class_method :issue!

  # The sign-in page makes a new ticket every two minutes while it is open, so
  # unanswered ones pile up. They carry nothing worth auditing; approved, used
  # and denied tickets are the audit trail and are kept.
  def self.prune!
    where(status: %w[pending expired], user_id: nil).where('expires_at < ?', 1.day.ago).delete_all
  end

  def scan?
    kind == 'scan'
  end

  def link?
    kind == 'link'
  end

  def expired?
    expires_at <= Time.current
  end

  def seconds_left
    [(expires_at - Time.current).ceil, 0].max
  end

  # The coarse, public state: pending, approved, used, denied or expired.
  # An unused ticket past its expiry is written back as expired, so the row
  # tells the truth after the fact as well as here.
  def state
    if %w[pending approved].include?(status) && expired?
      self.class.where(id: id, status: status).update_all(status: 'expired', updated_at: Time.current)
      self.status = 'expired'
    end
    status
  end

  # Every transition below is a single conditional UPDATE, so two requests
  # racing for the same ticket cannot both win: the database lets exactly one
  # of them match the WHERE clause, and the other sees 0 rows changed.

  def approve!(approver, ip:, user_agent:)
    transition!(from: 'pending', to: 'approved', kind: 'scan',
                user_id: approver.id, approved_at: Time.current,
                approver_ip: ip, approver_user_agent: user_agent.to_s.first(512))
  end

  def deny!(approver, ip:, user_agent:)
    transition!(from: 'pending', to: 'denied', kind: 'scan',
                user_id: approver.id, denied_at: Time.current,
                approver_ip: ip, approver_user_agent: user_agent.to_s.first(512))
  end

  # Returns :ok, or why not: :not_ready, :denied, :expired, :conflict
  # (already used) or :forbidden (a scan ticket claimed without its secret).
  def claim!(ip:, user_agent:, secret: nil)
    return :forbidden if scan? && !secret_matches?(secret)

    attrs = { used_at: Time.current, claimer_ip: ip, claimer_user_agent: user_agent.to_s.first(512) }
    return :ok if transition!(from: 'approved', to: 'used', kind: kind, **attrs)

    reload
    case state
    when 'pending' then :not_ready
    when 'denied' then :denied
    when 'expired' then :expired
    else :conflict
    end
  end

  def secret_matches?(secret)
    secret.present? && secret_digest.present? &&
      ActiveSupport::SecurityUtils.secure_compare(secret_digest, self.class.digest(secret))
  end

  private

  def transition!(from:, to:, kind:, **attrs)
    changed = self.class.where(id: id, kind: kind, status: from)
                        .where('expires_at > ?', Time.current)
                        .update_all(attrs.merge(status: to, updated_at: Time.current))
    return false unless changed == 1

    reload
    true
  end
end
