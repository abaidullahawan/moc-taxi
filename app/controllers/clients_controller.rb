# frozen_string_literal: true

# The public client profiles on the product sites (ClientProfile), in the
# landing pages' design:
#
#   GET /clients                 this host's site's clients; ?industry= narrows
#   GET /clients/:slug           one client
#
# Which site's clients a host shows is BlogPost.site_for_host, as for the
# blog. No login and no layout (complete documents on landing_tailwind.css). A
# developer can open a draft, or another site's client, with ?preview=1
# (ClientProfilesController links there).
class ClientsController < ApplicationController
  skip_before_action :authenticate_user!

  layout false

  def index
    @site = BlogPost.site_for_host(request.host)
    scope = ClientProfile.live.for_site(@site)
    @industries = scope.where.not(industry: nil).distinct.order(:industry).pluck(:industry)
    @industry = params[:industry].presence_in(@industries)
    scope = scope.where(industry: @industry) if @industry
    @clients = scope.in_order.to_a
  end

  def show
    @site = BlogPost.site_for_host(request.host)
    @client = ClientProfile.find_by(slug: params[:slug].to_s.downcase)
    visible = @client&.live? && @client.site.in?(['all', @site])
    # A draft, or a client listed on another site.
    @preview = @client && !visible && params[:preview].present? && current_user&.developer?
    return render(file: Rails.public_path.join('404.html'), status: :not_found, layout: false) unless visible || @preview

    @more = ClientProfile.live.for_site(@site).where.not(id: @client.id).in_order.limit(3).to_a
  end
end
