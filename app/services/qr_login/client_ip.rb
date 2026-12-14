# frozen_string_literal: true

require 'ipaddr'

module QrLogin
  # The visitor's IP, for rate limits and the device details on the approval
  # screen.
  #
  # Production sits behind Cloudflare, so request.remote_ip is a Cloudflare edge
  # address shared by many visitors (Rails only trusts private proxy ranges).
  # Cloudflare passes the real one in CF-Connecting-IP, but that header is only
  # believed when the request really came from a Cloudflare range; anyone
  # reaching the origin directly could otherwise pick their own IP and slip the
  # rate limit. Ranges from https://www.cloudflare.com/ips (2026-10-15).
  module ClientIp
    CLOUDFLARE_RANGES = %w[
      173.245.48.0/20 103.21.244.0/22 103.22.200.0/22 103.31.4.0/22
      141.101.64.0/18 108.162.192.0/18 190.93.240.0/20 188.114.96.0/20
      197.234.240.0/22 198.41.128.0/17 162.158.0.0/15 104.16.0.0/13
      104.24.0.0/14 172.64.0.0/13 131.0.72.0/22
      2400:cb00::/32 2606:4700::/32 2803:f800::/32 2405:b500::/32
      2405:8100::/32 2a06:98c0::/29 2c0f:f248::/32
    ].map { |cidr| IPAddr.new(cidr) }.freeze

    module_function

    def for(request)
      peer = request.remote_ip.to_s
      forwarded = request.headers['CF-Connecting-IP'].to_s.strip
      return forwarded if forwarded.present? && cloudflare?(peer) && valid?(forwarded)

      peer
    end

    def cloudflare?(ip)
      addr = IPAddr.new(ip)
      CLOUDFLARE_RANGES.any? { |range| range.family == addr.family && range.include?(addr) }
    rescue IPAddr::Error
      false
    end

    def valid?(ip)
      IPAddr.new(ip)
      true
    rescue IPAddr::Error
      false
    end

    # Loopback and LAN addresses: nothing to geolocate.
    def private?(ip)
      addr = IPAddr.new(ip)
      addr.loopback? || addr.private? || addr.link_local?
    rescue IPAddr::Error
      true
    end
  end
end
