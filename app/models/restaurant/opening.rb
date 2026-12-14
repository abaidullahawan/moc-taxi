# frozen_string_literal: true

module Restaurant
  # The restaurant open, from Open restaurant to Close restaurant (Restaurant
  # check-in). Orders taken meanwhile belong to it (OpenOrder), and count on
  # its business_date -- the day it opened -- so a night that runs past
  # midnight is one day in the reports, and its order numbers carry on.
  #
  # One open at a time: restaurant_openings.open_flag (unique). The first order
  # taken while the restaurant is closed opens it (auto_opened), so the till is
  # never blocked.
  class Opening < ApplicationRecord
    self.table_name = 'restaurant_openings'

    has_many :orders, class_name: 'Restaurant::Order', inverse_of: :opening, dependent: :restrict_with_error

    validates :business_date, :opened_at, presence: true

    scope :open_now, -> { where(closed_at: nil) }
    scope :latest_first, -> { order(opened_at: :desc) }

    def self.current
      open_now.latest_first.first
    end

    def open?
      closed_at.nil?
    end

    def length(now = Time.current)
      (closed_at || now) - opened_at
    end

    # "Mon 3 Nov, 05:02 PM – 02:10 AM", or "– open".
    def label
      close = closed_at ? closed_at.strftime(closed_at.to_date == opened_at.to_date ? '%I:%M %p' : '%a %I:%M %p') : 'open'
      "#{opened_at.strftime('%a %-d %b, %I:%M %p')} – #{close}"
    end

    def opened_by
      User.find_by(id: opened_by_id) if opened_by_id
    end

    def closed_by
      User.find_by(id: closed_by_id) if closed_by_id
    end
  end
end
