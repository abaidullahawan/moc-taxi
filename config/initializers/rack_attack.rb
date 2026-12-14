# frozen_string_literal: true

# Bot protection, in the app rather than only at Cloudflare:
# crm.dayimdevelopers.com resolves straight to the server, so a Cloudflare rule
# never sees its traffic.
#
#   1. Scanners -- /wp-login.php, /.env, /phpmyadmin ... are refused outright,
#      and an IP that probes twice in 10 minutes is banned for an hour.
#   2. Known crawler / attack-tool user agents are refused (AI and SEO
#      crawlers, sqlmap, nikto ...). Search engines are told off by
#      public/robots.txt instead; this is for the ones that ignore it.
#   3. Logins (web form and /api/auth/login) are throttled per IP and per
#      email, so a password can't be guessed at speed.
#   4. Every IP gets a generous overall cap, so one crawler can't occupy the
#      Passenger worker.
#
# The IP is the visitor's, not Cloudflare's: QrLogin::ClientIp believes
# CF-Connecting-IP only on requests that really came from a Cloudflare range.
# Loopback and LAN addresses (the deploy warm-up curl, the WhatsApp gateway's
# Docker webhooks) are never limited.
#
# Counters live in Redis in production, shared by every Passenger process. If
# Redis is down the store returns nothing and every request is let through.
#
# Off in tests. RACK_ATTACK=off switches it off anywhere without a deploy
# (passenger_env_var in the nginx site, then a restart).
module BotGuard
  # Paths no Rails route here ever uses: other stacks' admin pages and leaked
  # dotfiles. Only /.well-known (certbot) is a legitimate dot-path.
  SCANNER_PATH = %r{
    \.(?:php\d?|aspx?|jsp|cgi)(?:/|\z)
    | /\.(?!well-known)(?:env|git|svn|hg|aws|ssh|docker|vscode|idea|htaccess|htpasswd|DS_Store)
    | /(?:wp-admin|wp-login|wp-content|wp-includes|wordpress|xmlrpc|phpmyadmin|pma|myadmin|
          cgi-bin|vendor/phpunit|boaform|HNAP1|actuator|_ignition|telescope|solr|druid|
          config\.json|server-status|\.vscode|sftp-config\.json)(?:[/.]|\z)
  }xi

  # Crawlers that ignore robots.txt or have no business on a private CRM, and
  # attack tools. Deliberately NOT here: curl, python-requests and the like
  # (lead integrations post with them), Googlebot (robots.txt handles it) and
  # facebookexternalhit (WhatsApp / Facebook link previews).
  BAD_AGENT = /
    GPTBot|ChatGPT-User|OAI-SearchBot|CCBot|ClaudeBot|Claude-Web|anthropic-ai|
    Bytespider|PetalBot|Amazonbot|meta-externalagent|PerplexityBot|Diffbot|
    ImagesiftBot|Scrapy|AhrefsBot|SemrushBot|MJ12bot|DotBot|DataForSeoBot|
    BLEXBot|serpstatbot|SeekportBot|Barkrowler|
    sqlmap|nikto|nmap|masscan|zgrab|nuclei|wpscan|dirbuster|gobuster|ffuf|
    Nessus|Acunetix|Netsparker|WhatWeb|CensysInspect|Expanse
  /xi

  # Never counted by the overall cap: static files, the live socket, and the
  # machine-to-machine endpoints that arrive in bursts from one sender's IP
  # (Meta's servers, Zapier, a client's website posting leads).
  UNCOUNTED_PREFIXES = %w[
    /assets/ /packs/ /cable /rails/active_storage/
    /webhooks/ /whatsapp-events /api/
  ].freeze

  module_function

  def ip(req)
    req.env['bot_guard.ip'] ||= QrLogin::ClientIp.for(ActionDispatch::Request.new(req.env))
  end

  def scanner?(req)
    SCANNER_PATH.match?(req.path) && !req.path.start_with?('/rails/active_storage/')
  end

  def bad_agent?(req)
    BAD_AGENT.match?(req.user_agent.to_s)
  end

  def counted?(req)
    UNCOUNTED_PREFIXES.none? { |prefix| req.path.start_with?(prefix) }
  end

  def web_login?(req)
    req.post? && req.path == '/users/sign_in'
  end

  def api_login?(req)
    req.post? && req.path == '/api/auth/login'
  end

  # The email (or, for the API, user name) being tried, normalised the way
  # Devise looks it up, so case changes don't reset the count.
  def login_name(req)
    raw = web_login?(req) ? req.params.dig('user', 'email') : req.params['email']
    raw.to_s.strip.downcase.presence
  rescue StandardError # an unparseable body: still counted by IP
    nil
  end

  def limit(name, default)
    Integer(ENV.fetch("RACK_ATTACK_#{name}", default))
  end
end

Rack::Attack.enabled = !Rails.env.test? && ENV['RACK_ATTACK'] != 'off'

Rack::Attack.cache.store =
  if Rails.env.production?
    ActiveSupport::Cache::RedisCacheStore.new(
      url: ENV.fetch('REDIS_URL', 'redis://localhost:6379/0'),
      namespace: 'rack-attack',
      connect_timeout: 1, read_timeout: 0.5, write_timeout: 0.5, reconnect_attempts: 0
    )
  else
    ActiveSupport::Cache::MemoryStore.new
  end

Rack::Attack.safelist('loopback and LAN') do |req|
  QrLogin::ClientIp.private?(BotGuard.ip(req))
end

# 1. Scanners: refused every time; the second probe within 10 minutes bans
# the IP from the whole site for an hour.
Rack::Attack.blocklist('scanners') do |req|
  Rack::Attack::Fail2Ban.filter("scan:#{BotGuard.ip(req)}", maxretry: 2, findtime: 10.minutes, bantime: 1.hour) do
    BotGuard.scanner?(req)
  end
end

# 2. Crawler and attack-tool user agents.
Rack::Attack.blocklist('bad user agents') { |req| BotGuard.bad_agent?(req) }

# 3. Logins. A person mistyping a password a few times stays well inside
# these; a script trying a password list does not. Per IP allows a whole
# office signing in at 9am behind one address.
Rack::Attack.throttle('login/ip', limit: BotGuard.limit('LOGIN_IP', 20), period: 5.minutes) do |req|
  BotGuard.ip(req) if BotGuard.web_login?(req) || BotGuard.api_login?(req)
end

Rack::Attack.throttle('login/email', limit: BotGuard.limit('LOGIN_EMAIL', 8), period: 10.minutes) do |req|
  BotGuard.login_name(req) if BotGuard.web_login?(req) || BotGuard.api_login?(req)
end

Rack::Attack.throttle('password-reset/ip', limit: 5, period: 1.hour) do |req|
  BotGuard.ip(req) if req.post? && req.path == '/users/password'
end

# The sign-in page's QR code: each one is a database row.
Rack::Attack.throttle('qr-login/ip', limit: 30, period: 10.minutes) do |req|
  BotGuard.ip(req) if req.post? && req.path.start_with?('/qr-login/')
end

# 4. Overall: 10 requests a second, sustained for a minute, from one IP. A
# busy office with every terminal open stays far below; a crawler does not.
Rack::Attack.throttle('req/ip', limit: BotGuard.limit('REQ_PER_MIN', 600), period: 1.minute) do |req|
  BotGuard.ip(req) if BotGuard.counted?(req)
end

# Throttled: 429 with Retry-After, a page the person can read, JSON for the
# API and XHR. Blocked: a bare 403.
Rack::Attack.throttled_responder = lambda do |request|
  match = request.env['rack.attack.match_data'] || {}
  retry_after = (match[:period].to_i - (match[:epoch_time].to_i % match[:period].to_i)).clamp(1, 3600)
  wants_json = request.path.start_with?('/api/') || request.xhr? ||
               request.get_header('HTTP_ACCEPT').to_s.include?('application/json')
  body = 'Too many requests. Please wait a minute and try again.'
  if wants_json
    [429, { 'Content-Type' => 'application/json', 'Retry-After' => retry_after.to_s },
     [{ error: 'rate_limited', message: body, retry_after: retry_after }.to_json]]
  else
    [429, { 'Content-Type' => 'text/plain; charset=utf-8', 'Retry-After' => retry_after.to_s }, [body]]
  end
end

Rack::Attack.blocklisted_responder = lambda do |_request|
  [403, { 'Content-Type' => 'text/plain' }, ["Forbidden\n"]]
end

# One log line per refusal, so a wrongly blocked office can be found in
# production.log by its IP.
ActiveSupport::Notifications.subscribe(/\A(throttle|blocklist)\.rack_attack\z/) do |_name, _start, _finish, _id, payload|
  req = payload[:request]
  Rails.logger.warn(
    "[rack-attack] #{req.env['rack.attack.match_type']} #{req.env['rack.attack.matched']} " \
    "ip=#{BotGuard.ip(req)} #{req.request_method} #{req.path} ua=#{req.user_agent.to_s[0, 120].inspect}"
  )
end
