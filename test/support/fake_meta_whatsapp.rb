# frozen_string_literal: true

# A stand-in for Meta's Graph API behind WhatsappCloudApi, for tests. Off
# unless a test calls FakeMetaWhatsapp.start!, so no test reaches Meta.
#
#   FakeMetaWhatsapp.start!
#   FakeMetaWhatsapp.answer(%r{/messages\z}, { 'messages' => [{ 'id' => 'wamid.1' }] })
#   FakeMetaWhatsapp.calls  # => [{ method: 'POST', path:, query:, body: }, …]
#   FakeMetaWhatsapp.stop!  # in teardown
#
# Only WhatsappCloudApi#perform (the network call) is replaced, so Meta's
# answers still go through the client's own parsing and error messages.
module FakeMetaWhatsapp
  class << self
    attr_reader :calls

    def active?
      @active == true
    end

    def start!
      @active = true
      @calls = []
      @answers = []
    end

    def stop!
      @active = false
    end

    # The first answer whose pattern matches a request's path is used. reply:
    # a Hash (sent as JSON with 200), [status, Hash], or a String (raw bytes,
    # e.g. a media file, with 200).
    def answer(pattern, reply)
      @answers.unshift([pattern, reply])
    end

    def respond(uri, req)
      body = req.body.to_s
      parsed = req['Content-Type'].to_s.include?('json') ? (JSON.parse(body) rescue body) : body
      @calls << { method: req.method, path: uri.path, query: Rack::Utils.parse_query(uri.query.to_s), body: parsed,
                  auth: req['Authorization'] }
      found = @answers.find { |pattern, _| uri.path.match?(pattern) }
      raise "FakeMetaWhatsapp: no answer for #{req.method} #{uri.path}" unless found

      return [200, found.last] if found.last.is_a?(String)

      status, json = found.last.is_a?(Array) ? found.last : [200, found.last]
      [status, json.to_json]
    end
  end

  module Client
    private

    def perform(uri, req, timeout)
      FakeMetaWhatsapp.active? ? FakeMetaWhatsapp.respond(uri, req) : super
    end
  end
end

WhatsappCloudApi.prepend(FakeMetaWhatsapp::Client)
