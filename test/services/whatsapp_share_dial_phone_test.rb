# frozen_string_literal: true

require 'test_helper'

# WhatsappShare.dial_phone: the number a tel:/sms: link dials. Imported leads
# keep notes in the mobile field, and the raw field once reached the iOS
# dialer as one long string.
class WhatsappShareDialPhoneTest < ActiveSupport::TestCase
  test 'takes the first number out of a field full of notes' do
    raw = '0318 8509885;ebsite+most,osts-OneAug2026,ost-gives03188509865likelyaty,o;use 8509885'
    assert_equal '03188509885', WhatsappShare.dial_phone(raw)
  end

  test 'strips formatting and keeps a leading plus' do
    assert_equal '03001234567', WhatsappShare.dial_phone('0300-1234567')
    assert_equal '+923001234567', WhatsappShare.dial_phone(' +92 300 1234567')
    assert_equal '+923001234567', WhatsappShare.dial_phone('Ph: +92 300 1234567')
  end

  test 'picks the first of several numbers' do
    assert_equal '03001234567', WhatsappShare.dial_phone('0300 1234567 or 0321 7654321')
    assert_equal '03217654321', WhatsappShare.dial_phone('n/a, 0321-7654321')
  end

  test 'nil when nothing dialable' do
    assert_nil WhatsappShare.dial_phone(nil)
    assert_nil WhatsappShare.dial_phone('')
    assert_nil WhatsappShare.dial_phone('call after Aug 2026')
  end
end
