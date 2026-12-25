# frozen_string_literal: true

require 'test_helper'

# Contacts saved from the chat dock (WhatsappContact): one per company and
# number, found by the number's last 10 digits, and searchable by name.
class WhatsappContactTest < ActiveSupport::TestCase
  test 'saving again renames the one contact; names are tidied' do
    first = WhatsappContact.save_for!('test', '923004445555', "  Ali \n Raza ")
    again = WhatsappContact.save_for!('test', '923004445555', 'Ali Raza (Plot 12)')
    assert_equal first.id, again.id
    assert_equal ['Ali Raza (Plot 12)', '3004445555'], again.reload.values_at(:name, :tail)
    assert_equal 'Ali Raza', WhatsappContact.save_for!('other', '923004445555', "  Ali \n Raza ").name
  end

  test 'found by the last 10 digits of any form of the number, per company' do
    WhatsappContact.save_for!('test', '923004445555', 'Ali')
    WhatsappContact.save_for!('other', '923004445555', 'Someone else')
    assert_equal({ '3004445555' => 'Ali' }, WhatsappContact.names_for('test', ['+92 300 4445555', '03004445555', '923009999999']))
    assert_equal({}, WhatsappContact.names_for('test', []))
    assert_equal Set['3004445555'], WhatsappContact.tails_named('test', 'al')
    assert_empty WhatsappContact.tails_named('test', '%')
  end

  test 'a name and a full international number are needed' do
    assert_raises(ActiveRecord::RecordInvalid) { WhatsappContact.save_for!('test', '923004445555', ' ') }
    assert_raises(ActiveRecord::RecordInvalid) { WhatsappContact.save_for!('test', '3004445', 'Ali') }
    assert_raises(ActiveRecord::RecordInvalid) { WhatsappContact.save_for!('test', '923004445555', 'x' * 101) }
  end

  test 'remembers which phones it was saved in, and why the last try failed' do
    contact = WhatsappContact.save_for!('test', '923004445555', 'Ali')
    contact.phone_failed!('not connected')
    assert_equal 'not connected', contact.reload.phone_error
    contact.saved_on!('mocpos-test')
    contact.reload
    assert contact.saved_on?('mocpos-test')
    refute contact.saved_on?('mocpos-other')
    assert_nil contact.phone_error
  end
end
