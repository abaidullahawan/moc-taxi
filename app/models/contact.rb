class Contact < ApplicationRecord
  belongs_to :country , optional: true
  belongs_to :city , optional: true
  belongs_to :contactable, polymorphic: true
  enum status: %i[Permanent Current]
  has_paper_trail ignore: [:updated_at]
  def phone
    self.home.to_s+' '+self.office.to_s+' '+self.mobile.to_s
  end

  def phone_with_comma
    ([self.home.to_s]+[self.office.to_s]+[self.mobile.to_s]).uniq.reject(&:empty?).join(',')
  end
end