# frozen_string_literal: true

# What a business type's own invoice forms (app/views/v2/<type>/...) submit
# beyond the Pos forms: the party's contact rows and the QR code.
module VerticalVoucherFields
  private

  def permitted_attributes
    super + [:qr_code, { contacts_attributes: %i[id address mobile fax country_id city_id contactable_id
                                                 contactable_type _destroy] }]
  end
end
