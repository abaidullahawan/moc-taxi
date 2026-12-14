# frozen_string_literal: true

module QrLogin
  # "Chrome on Windows" from a user-agent string, for the approval screen and
  # the audit log. Deliberately coarse: enough for someone to recognise their
  # own laptop, not a fingerprint. Order matters - Edge and Opera also say
  # Chrome, and every Chromium browser also says Safari.
  module DeviceInfo
    BROWSERS = [
      ['Edge',             /Edg(?:e|A|iOS)?\/([\d]+)/],
      ['Opera',            /(?:OPR|OPiOS)\/([\d]+)/],
      ['Samsung Internet', /SamsungBrowser\/([\d]+)/],
      ['Firefox',          /(?:Firefox|FxiOS)\/([\d]+)/],
      ['Chrome',           /(?:Chrome|CriOS)\/([\d]+)/],
      ['Safari',           /Version\/([\d]+).*Safari/]
    ].freeze

    OPERATING_SYSTEMS = [
      ['iPadOS',   /iPad/],
      ['iOS',      /iPhone|iPod/],
      ['Android',  /Android/],
      ['ChromeOS', /CrOS/],
      ['Windows',  /Windows/],
      ['macOS',    /Mac OS X|Macintosh/],
      ['Linux',    /Linux/]
    ].freeze

    module_function

    def browser(user_agent)
      ua = user_agent.to_s
      BROWSERS.each do |name, pattern|
        match = ua.match(pattern)
        return "#{name} #{match[1]}" if match
      end
      'Unknown browser'
    end

    def os(user_agent)
      ua = user_agent.to_s
      OPERATING_SYSTEMS.each { |name, pattern| return name if ua.match?(pattern) }
      'Unknown system'
    end

    # "Chrome on Windows" - the browser without its version.
    def label(user_agent)
      "#{browser(user_agent).sub(/ \d+\z/, '')} on #{os(user_agent)}"
    end
  end
end
