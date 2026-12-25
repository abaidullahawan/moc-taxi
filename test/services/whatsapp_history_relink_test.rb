# frozen_string_literal: true

require 'test_helper'

# A number linked before it asked WhatsApp for the full history has only a
# recent slice on the gateway. Relinking brings the rest, and the lead card's
# top-up (WhatsappHistoryJob) must then read each phone's whole window again
# instead of its newest page. The marks live in SharedCache (Redis); each test
# uses its own instance name and removes its keys.
class WhatsappHistoryRelinkTest < ActiveSupport::TestCase
  Number = Struct.new(:instance)
  PHONE = '923001112222'

  setup do
    @number = Number.new("mocpos-relink-test-#{SecureRandom.hex(4)}")
    skip 'Redis is not reachable' unless SharedCache.write("probe/#{@number.instance}", 1, expires_in: 5)
  end

  teardown do
    SharedCache.delete("probe/#{@number.instance}")
    SharedCache.delete(WhatsappHistoryJob.key(:synced, @number, PHONE))
    SharedCache.delete("whatsapp-history-linked/#{@number.instance}")
  end

  def synced!(at)
    SharedCache.write(WhatsappHistoryJob.key(:synced, @number, PHONE), at, expires_in: 1.minute)
  end

  test 'a phone never read gets a full read' do
    assert WhatsappHistoryJob.full_read_due?(@number, PHONE)
  end

  test 'a phone read and never relinked reads the newest page only' do
    synced!(Time.current.to_i)
    refute WhatsappHistoryJob.full_read_due?(@number, PHONE)
  end

  test 'relinking makes the full read due again until one runs after the history had time to arrive' do
    synced!(2.days.ago.to_i)
    WhatsappHistoryJob.relinked!(@number.instance)
    assert WhatsappHistoryJob.full_read_due?(@number, PHONE)

    synced!(Time.current.to_i) # read straight after pairing: the history may still be coming
    assert WhatsappHistoryJob.full_read_due?(@number, PHONE)

    synced!((Time.current + WhatsappHistoryJob::HISTORY_ARRIVES_WITHIN + 1.second).to_i)
    refute WhatsappHistoryJob.full_read_due?(@number, PHONE)
  end

  test 'a mark from before marks held a time counts as read long ago' do
    synced!(true)
    refute WhatsappHistoryJob.full_read_due?(@number, PHONE)

    WhatsappHistoryJob.relinked!(@number.instance)
    assert WhatsappHistoryJob.full_read_due?(@number, PHONE)
  end
end
