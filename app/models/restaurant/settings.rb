# frozen_string_literal: true

module Restaurant
  # The module's settings, kept under one key of PosSetting#extra_settings (as
  # Branding keeps its own keys there): pos_settings is one row per tenant
  # database, and a column would have to land on every tenant first.
  #
  #   "restaurant": {
  #     "enabled": true,
  #     "kot":  { "paper": "80mm", "copies": 1, "auto_print": true },
  #     "bill": { "paper": "80mm", "copies": 1, "auto_print": true },
  #     "delivery": { "charge": "150.0" }
  #   }
  #
  # The browser picks the printer, not the app: each ticket type prints from a
  # page of its own, so a station can point each one at a different default
  # printer (Chrome --kiosk-printing per station, for instance).
  class Settings
    KEY = 'restaurant'
    TICKETS = %w[kot bill].freeze
    PAPERS = { '80mm' => 80, '58mm' => 58 }.freeze
    TICKET_DEFAULTS = { 'paper' => '80mm', 'copies' => 1, 'auto_print' => true }.freeze

    def self.for(pos_setting = PosSetting.first)
      new(pos_setting)
    end

    attr_reader :pos_setting

    def initialize(pos_setting)
      @pos_setting = pos_setting
    end

    def raw
      value = pos_setting&.extra_settings.try(:[], KEY)
      value.is_a?(Hash) ? value : {}
    end

    def enabled?
      ActiveModel::Type::Boolean.new.cast(raw['enabled']) == true
    end

    def ticket(kind)
      TICKET_DEFAULTS.merge(raw[kind.to_s].is_a?(Hash) ? raw[kind.to_s] : {})
    end

    def paper_mm(kind)
      PAPERS.fetch(ticket(kind)['paper'], 80)
    end

    def copies(kind)
      ticket(kind)['copies'].to_i.clamp(1, 5)
    end

    def auto_print?(kind)
      ActiveModel::Type::Boolean.new.cast(ticket(kind)['auto_print']) != false
    end

    # What a new delivery order charges for delivery (OpenOrder); the till
    # can change it on the order.
    def delivery_charge
      value = raw['delivery'].is_a?(Hash) ? raw['delivery']['charge'] : nil
      [value.to_d, 0.to_d].max
    rescue ArgumentError
      0.to_d
    end

    # Writes the settings back, leaving the other extra_settings keys alone.
    # delivery_charge: nil keeps the one saved.
    def update!(enabled:, tickets:, delivery_charge: nil)
      value = { 'enabled' => ActiveModel::Type::Boolean.new.cast(enabled) == true }
      charge = delivery_charge.nil? ? self.delivery_charge : [delivery_charge.to_s.to_d, 0.to_d].max
      value['delivery'] = { 'charge' => charge.to_s('F') }
      TICKETS.each do |kind|
        given = tickets.fetch(kind, {})
        value[kind] = {
          'paper' => PAPERS.key?(given['paper']) ? given['paper'] : TICKET_DEFAULTS['paper'],
          'copies' => given['copies'].to_i.clamp(1, 5),
          'auto_print' => ActiveModel::Type::Boolean.new.cast(given['auto_print']) == true
        }
      end
      extra = (pos_setting.extra_settings.is_a?(Hash) ? pos_setting.extra_settings : {}).merge(KEY => value)
      pos_setting.update!(extra_settings: extra)
    end
  end
end
