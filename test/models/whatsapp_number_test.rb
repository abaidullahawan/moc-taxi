# frozen_string_literal: true

require 'test_helper'

# A company's WhatsApp numbers: the original instance becomes the default,
# users send from the number they are assigned to (else the default), and a
# user is on one number at a time.
class WhatsappNumberTest < ActiveSupport::TestCase
  COMPANY = 'test_wa_company'

  setup do
    @saved_prefix = ENV['EVOLUTION_INSTANCE_PREFIX']
    ENV['EVOLUTION_INSTANCE_PREFIX'] = 'mocpos'
  end

  teardown do
    WhatsappNumber.where(company: [COMPANY, 'test_wa_other']).delete_all
    @saved_prefix ? ENV['EVOLUTION_INSTANCE_PREFIX'] = @saved_prefix : ENV.delete('EVOLUTION_INSTANCE_PREFIX')
  end

  def add(label, users: [], default: false)
    WhatsappNumber.create!(company: COMPANY, label: label, instance: WhatsappNumber.new_instance_name(COMPANY),
                           user_ids: users, is_default: default)
  end

  test 'the original instance is filed once, as the default' do
    numbers = WhatsappNumber.for_company(COMPANY)

    assert_equal 1, numbers.size
    assert_equal 'mocpos-test_wa_company', numbers.first.instance
    assert numbers.first.is_default?
    assert_equal numbers.map(&:id), WhatsappNumber.for_company(COMPANY).map(&:id)
  end

  test 'new numbers get their own instance, never the original name' do
    primary = WhatsappNumber.for_company(COMPANY).first
    sales = add('Sales')

    assert_match(/\Amocpos-test_wa_company-\h{6}\z/, sales.instance)
    refute_equal primary.instance, sales.instance
  end

  test 'a user sends from their assigned number, everyone else from the default' do
    primary = WhatsappNumber.for_company(COMPANY).first
    sales = add('Sales', users: [11, 12])
    numbers = WhatsappNumber.for_company(COMPANY)

    assert_equal sales, WhatsappNumber.pick_for(numbers, Struct.new(:id).new(12))
    assert_equal primary, WhatsappNumber.pick_for(numbers, Struct.new(:id).new(99))
    assert_equal primary, WhatsappNumber.pick_for(numbers, nil)
  end

  test 'assigning a user to one number takes them off the others' do
    WhatsappNumber.for_company(COMPANY)
    sales = add('Sales', users: [11, 12])
    accounts = add('Accounts', users: [12, 13])

    assert_equal [11], sales.reload.assigned_user_ids
    assert_equal [12, 13], accounts.reload.assigned_user_ids
  end

  test 'another company is never touched by an assignment' do
    other = WhatsappNumber.create!(company: 'test_wa_other', label: 'Theirs', instance: 'mocpos-test_wa_other', user_ids: [11])
    add('Sales', users: [11])

    assert_equal [11], other.reload.assigned_user_ids
  end

  test 'make_default! leaves one default' do
    primary = WhatsappNumber.for_company(COMPANY).first
    sales = add('Sales')
    sales.make_default!

    assert_equal [sales.id], WhatsappNumber.for_company_key(COMPANY).where(is_default: true).pluck(:id)
    refute primary.reload.is_default?
    assert_equal sales, WhatsappNumber.for_company(COMPANY).first
  end

  test 'a company links at most MAX_PER_COMPANY numbers' do
    WhatsappNumber.for_company(COMPANY)
    (WhatsappNumber::MAX_PER_COMPANY - 1).times { |i| add("Extra #{i}") }
    extra = WhatsappNumber.new(company: COMPANY, label: 'One too many', instance: WhatsappNumber.new_instance_name(COMPANY))

    refute extra.save
    assert_match(/at most #{WhatsappNumber::MAX_PER_COMPANY}/, extra.errors.full_messages.to_sentence)
  end
end
