# frozen_string_literal: true

require 'test_helper'

# A shared invoice reaches the dock as a document with its size and pages
# (WhatsappInbox.document_of), whichever way Evolution stored them.
class WhatsappDocumentCardTest < ActiveSupport::TestCase
  def read(body)
    WhatsappInbox.message({ 'key' => { 'id' => 'DOC1', 'remoteJid' => '923001230001@s.whatsapp.net', 'fromMe' => true },
                            'messageType' => 'documentMessage', 'message' => body, 'messageTimestamp' => 1_790_000_000,
                            'status' => 'DELIVERY_ACK' })
  end

  PDF = { 'fileName' => 'Sale Order 1-852.pdf', 'mimetype' => 'application/pdf', 'caption' => "Dear Ali,\nattached",
          'pageCount' => 3 }.freeze

  test 'an invoice with its caption' do
    m = read('documentMessage' => PDF.merge('fileLength' => { 'low' => 10_990, 'high' => 0, 'unsigned' => true }))
    assert_equal ['document', 'Sale Order 1-852.pdf', 'delivered'], m.values_at(:kind, :file_name, :status)
    assert_equal({ mime: 'application/pdf', size: 10_990, pages: 3 }, m[:doc])
    assert_equal "📄 Sale Order 1-852.pdf Dear Ali,\nattached", m[:text]
  end

  test 'one wrapped with its caption, its size as text' do
    m = read('documentWithCaptionMessage' => { 'message' => { 'documentMessage' => PDF.merge('fileLength' => '2048') } })
    assert_equal 'document', m[:kind]
    assert_equal 2048, m[:doc][:size]
  end

  test 'a text has no document' do
    assert_not read('conversation' => 'Invoice').key?(:doc)
  end
end
