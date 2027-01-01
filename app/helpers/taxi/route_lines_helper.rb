# frozen_string_literal: true

module Taxi
  module RouteLinesHelper
    include TaxiRouteLineFields

    def taxi_driver_staff_phone_options(staffs)
      staffs.filter_map do |staff|
        phone = staff.phone.to_s.strip
        next if phone.blank?

        label = staff.name.present? ? "#{phone} — #{staff.name}" : phone
        [label, staff.id]
      end
    end

    def taxi_route_line_driver_pay(item)
      raw = item&.public_send(DRIVER_PAY_ATTR).to_s.strip
      return 0.0 if raw.blank? || raw == '0'

      raw.to_f
    end

    def taxi_route_line_company_remaining(item)
      item.total_sale_price.to_f.round(2) - taxi_route_line_driver_pay(item).round(2)
    end

    def taxi_route_line_driver_name(item)
      name = item&.public_send(DRIVER_NAME_ATTR).to_s.strip
      name.present? && name != '0' ? name : nil
    end

    def taxi_route_line_payment_status(item)
      raw = item&.public_send(PAYMENT_STATUS_ATTR).to_s.strip
      return nil if raw.blank? || raw == '0'

      PAYMENT_STATUSES.include?(raw) ? raw : raw
    end

    def taxi_route_payment_status_select_options(selected = nil)
      options_for_select(PAYMENT_STATUSES, selected)
    end

    def taxi_route_payment_status_expand_class(item)
      case taxi_route_line_payment_status(item)
      when 'Cancel' then 'taxi-psd-expand--cancel'
      when 'Cash Paid', 'Voucher Paid' then 'taxi-psd-expand--paid'
      when 'Cash Unpaid', 'Voucher Unpaid' then 'taxi-psd-expand--unpaid'
      else 'taxi-psd-expand--neutral'
      end
    end
  end
end