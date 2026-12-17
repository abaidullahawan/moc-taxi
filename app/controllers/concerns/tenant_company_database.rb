# frozen_string_literal: true

# Runs a block against one tenant's database, then restores the request's
# connection. Same pattern as PosSettingsController#with_company_database.
module TenantCompanyDatabase
  extend ActiveSupport::Concern

  private

  def with_company_database(company)
    ActiveRecord::Base.establish_connection("#{Rails.env}_#{company}".to_sym)
    yield
  ensure
    Thread.current[:ar_connection_key] = nil
    ApplicationRecord.set_connection
  end
end