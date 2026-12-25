# frozen_string_literal: true

# Every company has its pos_settings row, and pages and models read it, so each
# test starts with one (@pos_setting).
module CompanyBuilders
  def self.included(base)
    base.setup { @pos_setting = create_pos_setting }
  end

  def create_pos_setting(extra_settings: {})
    code = SecureRandom.hex(3)
    account = Account.create!(title: "Cash-#{code}", code: "ACC-#{code}", amount: 0)
    # expiry_date: the navbar counts the days left on it; sys_type: the sidebar
    # builds its route names from it.
    PosSetting.create!(name: "Company-#{code}", account: account, extra_settings: extra_settings,
                       expiry_date: 1.year.from_now, sys_type: 'Taxi')
  end
end

ActiveSupport::TestCase.include CompanyBuilders
