# The old per-serial screen, of both sides. Warranties In & Out
# (ProductWarrantiesController#index) lists the same rows now, so this sends
# there.
class SerialNumbersController < ApplicationController
  before_action :check_access

  def index
    redirect_to product_warranties_path(request.query_parameters.slice('serial'))
  end
end
