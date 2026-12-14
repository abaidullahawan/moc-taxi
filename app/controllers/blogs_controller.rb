# frozen_string_literal: true

# The public blog on the product sites (BlogPost), in the landing pages'
# design:
#
#   GET /blogs          the posts for this host's site, newest first
#   GET /blogs/:slug    one post
#
# Which site's posts a host shows is BlogPost.site_for_host: crm. and food.
# get their own (and the 'all' posts), every other host the POS ones.
#
# No login and no layout (complete documents on landing_tailwind.css, like
# home/index). A developer can open a draft or a scheduled post with
# ?preview=1 (BlogPostsController links there).
class BlogsController < ApplicationController
  skip_before_action :authenticate_user!

  layout false

  PER_PAGE = 12

  def index
    @site = BlogPost.site_for_host(request.host)
    @page = [params[:page].to_i, 1].max
    scope = BlogPost.live.for_site(@site).newest_first
    @total = scope.count
    @posts = scope.offset((@page - 1) * PER_PAGE).limit(PER_PAGE).to_a
    @pages = (@total / PER_PAGE.to_f).ceil
  end

  def show
    @site = BlogPost.site_for_host(request.host)
    @post = BlogPost.find_by(slug: params[:slug].to_s.downcase)
    visible = @post&.live? && @post.site.in?(['all', @site])
    # A draft, a scheduled post, or one for another site's blog.
    @preview = @post && !visible && params[:preview].present? && current_user&.developer?
    return render(file: Rails.public_path.join('404.html'), status: :not_found, layout: false) unless visible || @preview

    @more = BlogPost.live.for_site(@site).where.not(id: @post.id).newest_first.limit(3).to_a
  end
end
