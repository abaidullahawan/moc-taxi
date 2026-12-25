# frozen_string_literal: true

# An in-memory Evolution API gateway for tests (EvolutionApi). Off unless a
# test calls FakeEvolution.start!, so no test ever reaches a real gateway; the
# local one can have a real phone linked.
#
#   FakeEvolution.start!
#   FakeEvolution.link('mocpos-test', phone: '923001112222')
#   FakeEvolution.calls  # => [[:get, '/instance/connectionState/mocpos-test'], …]
#   FakeEvolution.stop!  # in teardown
module FakeEvolution
  Instance = Struct.new(:state, :phone, :profile_name)

  class << self
    # archive_error: archiveChat answers 400 with it (an old chat Evolution
    # finds no last message for).
    attr_accessor :archive_error
    attr_reader :instances, :calls, :messages, :off_whatsapp, :settings, :chats, :voice_notes, :groups, :archives,
                :labels, :chat_labels, :label_changes, :sent_texts, :reactions_sent, :edits_sent, :deletes_sent,
                :media_files, :media_sent, :stickers_sent, :participants

    def active?
      @active == true
    end

    def start!
      @active = true
      @instances = {}
      @calls = []
      @settings = {} # instance => what /settings/set was given
      # instance => what findChats lists, newest first (none unless a test adds
      # them): a jid, or a whole chat record ({ 'remoteJid' =>, 'pushName' => }).
      @chats = Hash.new { |h, k| h[k] = [] }
      @off_whatsapp = [] # numbers whatsappNumbers answers as not on WhatsApp
      @messages = Hash.new { |h, k| h[k] = [] } # [instance, jid] => records, any order
      @voice_notes = [] # what each sendWhatsAppAudio was given
      @groups = Hash.new { |h, k| h[k] = [] } # instance => fetchAllGroups entries
      @participants = {} # group jid => /group/participants entries
      @archives = [] # [instance, chat, archive] per archiveChat
      @archive_error = nil
      @labels = Hash.new { |h, k| h[k] = [] } # instance => findLabels entries
      @chat_labels = Hash.new { |h, k| h[k] = {} } # instance => { jid => [label ids] }
      @label_changes = [] # [instance, number, labelId, action] per handleLabel
      @sent_texts = [] # what each sendText was given
      @reactions_sent = [] # what each sendReaction was given
      @edits_sent = [] # what each updateMessage was given
      @deletes_sent = [] # what each deleteMessageForEveryone was given
      @media_files = {} # message id => getBase64FromMediaMessage's answer
      @media_sent = [] # what each sendMedia was given
      @stickers_sent = [] # what each sendSticker was given
      @saved_env = ENV.to_h.slice('EVOLUTION_API_URL', 'EVOLUTION_API_KEY', 'EVOLUTION_INSTANCE_PREFIX')
      ENV['EVOLUTION_API_URL'] = 'http://evolution.test'
      ENV['EVOLUTION_API_KEY'] = 'test-key'
      ENV['EVOLUTION_INSTANCE_PREFIX'] = 'mocpos'
    end

    def stop!
      @active = false
      %w[EVOLUTION_API_URL EVOLUTION_API_KEY EVOLUTION_INSTANCE_PREFIX].each { |k| ENV.delete(k) }
      (@saved_env || {}).each { |k, v| ENV[k] = v }
    end

    def link(name, phone:, profile_name: 'Test Phone')
      instances[name] = Instance.new('open', phone, profile_name)
    end

    # A stored photo / voice note / video / document message (type:
    # 'imageMessage', …), with its file for getBase64FromMediaMessage when
    # data is given (else WhatsApp no longer has it).
    def add_media(instance, jid, type:, at:, data: nil, mimetype: 'image/jpeg', file_name: nil, size: nil,
                  id: SecureRandom.hex(8))
      media = { 'mimetype' => mimetype, 'fileName' => file_name, 'fileLength' => (size || data&.bytesize).to_s }.compact
      messages[[instance, jid]] << {
        'key' => { 'id' => id, 'remoteJid' => jid, 'fromMe' => false }, 'messageType' => type,
        'message' => { type => media }, 'messageTimestamp' => at.to_i
      }
      if data
        media_files[id] = { 'base64' => Base64.strict_encode64(data), 'mimetype' => mimetype, 'fileName' => file_name }
      end
      id
    end

    # A stored message, as Evolution's findMessages returns it.
    def add_message(instance, jid, text:, at:, from_me: false, push_name: nil, id: SecureRandom.hex(8))
      messages[[instance, jid]] << {
        'key' => { 'id' => id, 'remoteJid' => jid, 'fromMe' => from_me },
        'pushName' => push_name, 'messageType' => 'conversation',
        'message' => { 'conversation' => text }, 'messageTimestamp' => at.to_i
      }
    end

    def called?(verb, path)
      calls.include?([verb, path])
    end

    # Answers like Evolution v2 for the paths EvolutionApi uses.
    def answer(verb, path, body)
      calls << [verb, path]
      path, query = path.split('?', 2) # fetchAllGroups' ?getParticipants=, findChatByRemoteJid's ?remoteJid=
      params = Rack::Utils.parse_query(query.to_s)
      name = path.split('/').last
      found = instances[name]
      case [verb, path.sub(%r{/[^/]+\z}, '/:i')]
      when [:get, '/instance/connectionState/:i'] then found ? { 'instance' => { 'state' => found.state } } : :missing
      when [:post, '/instance/:i'] # /instance/create
        instances[body['instanceName']] ||= Instance.new('close', nil, nil)
        {}
      when [:get, '/instance/connect/:i'] then { 'base64' => "data:image/png;base64,QR-#{name}", 'pairingCode' => 'ABCD1234' }
      # Evolution refuses to log out an instance that is already closed (never
      # linked, or unlinked): 400 "The "x" instance is not connected".
      when [:delete, '/instance/logout/:i']
        return :missing unless found
        return [:bad_request, %(The "#{name}" instance is not connected)] if found.state == 'close'

        found.state = 'close'
        {}
      # Evolution drops what it stored for the instance too (cleaningStoreData).
      when [:delete, '/instance/delete/:i']
        return :missing unless instances.delete(name)

        chats.delete(name)
        messages.delete_if { |(i, _), _| i == name }
        settings.delete(name)
        {}
      when [:post, '/instance/restart/:i'] then found ? { 'instance' => { 'instanceName' => name, 'state' => found.state } } : :missing
      when [:get, '/instance/:i'] # /instance/fetchInstances
        instances.map do |n, i|
          { 'name' => n, 'connectionStatus' => i.state, 'profileName' => i.profile_name,
            'ownerJid' => i.phone && "#{i.phone}@s.whatsapp.net" }
        end
      when [:post, '/chat/whatsappNumbers/:i'] then Array(body['numbers']).map { |n| { 'exists' => !off_whatsapp.include?(n.to_s), 'number' => n } }
      # Newest first, as many as take: says (Evolution: every chat without it).
      when [:post, '/chat/findChats/:i']
        list = chats[name].map { |c| c.is_a?(Hash) ? c : { 'remoteJid' => c } }
        jid = body.is_a?(Hash) && body.dig('where', 'remoteJid')
        list = list.select { |c| c['remoteJid'] == jid } if jid
        list = list.drop(body['skip'].to_i) if body.is_a?(Hash) && body['skip']
        body.is_a?(Hash) && body['take'] ? list.first(body['take'].to_i) : list
      when [:post, '/chat/findContacts/:i'] then []
      when [:get, '/group/fetchAllGroups/:i'] then groups[name]
      # One group by ?groupJid=, from the same entries; 404 for any other.
      when [:get, '/group/findGroupInfos/:i'] then groups[name].find { |g| g['id'] == params['groupJid'] } || :missing
      # A group's members by ?groupJid=; 404 for a group the number is not in.
      when [:get, '/group/participants/:i']
        participants[params['groupJid']] ? { 'participants' => participants[params['groupJid']] } : :missing
      when [:get, '/label/findLabels/:i'] then labels[name]
      when [:get, '/chat/findChatByRemoteJid/:i']
        { 'remoteJid' => params['remoteJid'], 'labels' => chat_labels[name][params['remoteJid']] }
      when [:post, '/label/handleLabel/:i']
        label_changes << [name, body['number'], body['labelId'], body['action']]
        { 'labelId' => body['labelId'] }
      when [:post, '/chat/archiveChat/:i']
        return [:bad_request, archive_error] if archive_error

        archives << [name, body['chat'], body['archive']]
        { 'chatId' => body['chat'], 'archived' => true }
      # A sent text, answered like Evolution v2 (and kept in the store).
      when [:post, '/message/sendText/:i']
        sent_texts << body
        jid = body['number'].to_s.include?('@') ? body['number'] : "#{body['number']}@s.whatsapp.net"
        add_message(name, jid, text: body['text'], at: Time.current, from_me: true).then do |records|
          records.last.merge('status' => 'PENDING')
        end
      # A reaction: kept as given; Evolution answers with the reaction message.
      when [:post, '/message/sendReaction/:i']
        reactions_sent << body
        { 'key' => { 'id' => SecureRandom.hex(8), 'remoteJid' => body.dig('key', 'remoteJid'), 'fromMe' => true },
          'message' => { 'reactionMessage' => { 'key' => body['key'], 'text' => body['reaction'] } }, 'status' => 'PENDING' }
      # An edit: kept as given; Evolution answers with the edit it sent.
      when [:post, '/chat/updateMessage/:i']
        edits_sent << body
        { 'key' => { 'id' => SecureRandom.hex(8), 'remoteJid' => body.dig('key', 'remoteJid'), 'fromMe' => true },
          'message' => { 'protocolMessage' => { 'key' => body['key'], 'type' => 'MESSAGE_EDIT',
                                                'editedMessage' => { 'conversation' => body['text'] } } } }
      # "Delete for everyone": kept as given; Evolution answers with the revoke.
      when [:delete, '/chat/deleteMessageForEveryone/:i']
        deletes_sent << body
        { 'key' => { 'id' => SecureRandom.hex(8), 'remoteJid' => body['remoteJid'], 'fromMe' => true },
          'message' => { 'protocolMessage' => { 'key' => body.slice('id', 'remoteJid', 'fromMe'), 'type' => 'REVOKE' } } }
      # A sent voice note: kept as given (voice_notes) and stored as an
      # audioMessage, the way Evolution v2 answers it.
      when [:post, '/message/sendWhatsAppAudio/:i']
        voice_notes << body
        jid = body['number'].to_s.include?('@') ? body['number'] : "#{body['number']}@s.whatsapp.net"
        record = { 'key' => { 'id' => SecureRandom.hex(8), 'remoteJid' => jid, 'fromMe' => true },
                   'messageType' => 'audioMessage', 'messageTimestamp' => Time.current.to_i,
                   'message' => { 'audioMessage' => { 'ptt' => true, 'mimetype' => 'audio/ogg; codecs=opus', 'seconds' => 1 } } }
        messages[[name, jid]] << record
        record.merge('status' => 'PENDING')
      # A message's file, as getBase64FromMediaMessage answers it; 400 for one
      # WhatsApp no longer has.
      when [:post, '/chat/getBase64FromMediaMessage/:i']
        media_files[body.dig('message', 'key', 'id')] || [:bad_request, 'Failed to fetch stream from https://mmg.whatsapp.net/x']
      # A sent photo / video / document, or sticker: kept as given.
      when [:post, '/message/sendMedia/:i'], [:post, '/message/sendSticker/:i']
        (path.include?('Sticker') ? stickers_sent : media_sent) << body
        jid = body['number'].to_s.include?('@') ? body['number'] : "#{body['number']}@s.whatsapp.net"
        { 'key' => { 'id' => SecureRandom.hex(8), 'remoteJid' => jid, 'fromMe' => true },
          'messageType' => 'documentMessage', 'messageTimestamp' => Time.current.to_i,
          'message' => { 'documentMessage' => { 'fileName' => body['fileName'].to_s } }, 'status' => 'PENDING' }
      # Newest first, paged like Evolution v2 (offset is the page size).
      when [:post, '/chat/findMessages/:i']
        per = body['offset'].to_i.nonzero? || 50
        page = [body['page'].to_i, 1].max
        type = body.dig('where', 'messageType')
        # By kind across every chat (EvolutionApi#media_messages), or one chat.
        all = if type
                messages.select { |(i, _), _| i == name }.values.flatten.select { |m| m['messageType'] == type }
              else
                messages[[name, body.dig('where', 'key', 'remoteJid')]]
              end
        all = all.sort_by { |m| -m['messageTimestamp'] }
        { 'messages' => { 'total' => all.size, 'pages' => (all.size.to_f / per).ceil,
                          'records' => all.slice((page - 1) * per, per) || [] } }
      when [:get, '/webhook/find/:i'] then :missing
      # Instance settings (EvolutionApi#sync_full_history): Evolution's defaults
      # until set.
      when [:get, '/settings/find/:i']
        found ? settings.fetch(name) { EvolutionApi::SETTINGS.dup } : :missing
      when [:post, '/settings/set/:i']
        return :missing unless found

        settings[name] = body
        { 'settings' => body }
      else raise "FakeEvolution: no answer for #{verb.upcase} #{path}"
      end
    end
  end

  # Prepended to EvolutionApi: routes #request to the fake while it is on.
  module Gateway
    private

    def request(verb, path, body: nil, allow_missing: false, timeout: nil)
      return super unless FakeEvolution.active?

      result = FakeEvolution.answer(verb, path, body&.deep_stringify_keys || {})
      raise EvolutionApi::Error, "WhatsApp gateway error 400: #{result.last}" if result.is_a?(Array) && result.first == :bad_request
      return result unless result == :missing
      return nil if allow_missing

      raise EvolutionApi::Error, 'WhatsApp gateway error 404: not found'
    end
  end
end

EvolutionApi.prepend(FakeEvolution::Gateway)
