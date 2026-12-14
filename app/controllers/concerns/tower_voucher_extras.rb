# frozen_string_literal: true

# Tower invoices choose a deposit type (dispatched_to) from the list configured
# on the POS setting.
module TowerVoucherExtras
  private

  def set_form_collections
    super
    @dispatched_values = @pos_setting&.extra_settings&.dig('dispatched_values') || []
  end
end
