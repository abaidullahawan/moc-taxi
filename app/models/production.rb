class Production < ApplicationRecord
  belongs_to :product , optional: true
  has_many :materials, dependent: :delete_all
  # Booked days keep their copy of the formula (DailyProduction#copy_formula),
  # so deleting the formula only unlinks them.
  has_many :daily_productions, dependent: :nullify
  accepts_nested_attributes_for :materials,reject_if: :all_blank, allow_destroy: true

  has_paper_trail ignore: [:updated_at]

  # status is a plain integer column holding Sale's statuses (Clear 0, Order 1,
  # UnClear 2) -- the form offers those, by number.
  def status_label
    Sale.statuses.key(status)&.humanize
  end

end
