# Be sure to restart your server when you modify this file.

# httponly and same_site: :lax are spelled out rather than left to the
# defaults. :lax, not :strict - a QR approval link opened from a phone's
# camera app is a cross-site top-level navigation, and :strict would arrive
# without the session and always ask the user to sign in.
#
# `secure` is opt-in through SESSION_COOKIE_SECURE=1, not tied to production.
# Rack refuses to write a secure session cookie on a request it does not see
# as https, and production terminates TLS at Cloudflare in front of nginx with
# force_ssl off; unless nginx passes X-Forwarded-Proto: https through, turning
# this on would silently stop every login from sticking. Check that header
# reaches the app (request.ssl? is true) before setting the variable.
#
# Cookie store is limited to ~4KB. The taxi sale book stashes long filter URLs
# in session[:referrer]; PDF export + Ransack blew past that so the browser
# stopped sending _pos_session and every PDF tab looked like a logout.
# Only the session id lives in the cookie; payload is in the `sessions` table
# (activerecord-session_store is already in the Gemfile).
require 'active_record/session_store'

Rails.application.config.session_store :active_record_store,
                                       key: '_pos_session',
                                       httponly: true,
                                       same_site: :lax,
                                       secure: ENV['SESSION_COOKIE_SECURE'] == '1',
                                       expire_after: 10.hours