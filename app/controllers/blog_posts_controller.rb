# frozen_string_literal: true

# Developer Tools → Blog posts: writing the posts the product sites show at
# /blogs (BlogPost, BlogsController). Developers only.
#
#   GET    index     every post, drafts included, with a site/status filter
#   GET    new/edit  the editor: Markdown with a toolbar, live preview, image
#                    uploads
#   POST   create, PATCH update, DELETE destroy
#   POST   preview   JSON { html: } for the editor's preview pane
#   POST   images    an uploaded photo (params[:file]), saved under
#                    public/uploads/blog (a Capistrano linked dir, so it
#                    survives deploys); JSON { url: }
class BlogPostsController < ApplicationController
  before_action :require_developer
  before_action :set_post, only: %i[edit update destroy]

  IMAGE_TYPES = { 'image/jpeg' => 'jpg', 'image/png' => 'png', 'image/webp' => 'webp', 'image/gif' => 'gif' }.freeze
  MAX_IMAGE = 5.megabytes
  UPLOAD_DIR = 'uploads/blog'

  def index
    @site = params[:site].presence_in(BlogPost::SITES.keys)
    @status = params[:status].presence_in(%w[draft published scheduled])
    scope = BlogPost.newest_first
    scope = scope.where(site: @site) if @site
    scope = case @status
            when 'draft' then scope.where(status: 'draft')
            when 'published' then scope.live
            when 'scheduled' then scope.where(status: 'published').where('published_at > ?', Time.current)
            else scope
            end
    @posts = scope.to_a
    @counts = BlogPost.group(:status).count
  end

  def new
    @post = BlogPost.new(site: 'all', status: 'draft', author_name: current_user.name)
  end

  def create
    @post = BlogPost.new(post_params.merge(created_by_id: current_user.id, updated_by_id: current_user.id))
    if @post.save
      redirect_to edit_blog_post_path(@post), notice: saved_message
    else
      render :new, status: :unprocessable_entity
    end
  end

  def edit; end

  def update
    if @post.update(post_params.merge(updated_by_id: current_user.id))
      redirect_to edit_blog_post_path(@post), notice: saved_message
    else
      render :edit, status: :unprocessable_entity
    end
  end

  def destroy
    @post.destroy!
    redirect_to blog_posts_path, notice: "“#{@post.title}” was deleted."
  end

  def preview
    render json: { html: BlogMarkdown.render(params[:body].to_s.first(200_000)) }
  end

  # The type is read from the file's bytes, not its name.
  def images
    file = params[:file]
    return render json: { error: 'Choose an image to upload.' }, status: :unprocessable_entity unless file.respond_to?(:read)
    return render json: { error: 'Images can be at most 5 MB.' }, status: :unprocessable_entity if file.size > MAX_IMAGE

    ext = IMAGE_TYPES[Marcel::MimeType.for(file.tempfile, name: file.original_filename)]
    return render json: { error: 'Only JPG, PNG, WebP and GIF images can be uploaded.' }, status: :unprocessable_entity unless ext

    relative = File.join(UPLOAD_DIR, Time.current.strftime('%Y/%m'), "#{SecureRandom.hex(10)}.#{ext}")
    path = Rails.public_path.join(relative)
    FileUtils.mkdir_p(path.dirname)
    FileUtils.cp(file.tempfile.path, path)
    File.chmod(0o644, path)
    render json: { url: "/#{relative}" }
  end

  private

  def require_developer
    return if current_user&.developer?

    respond_to do |format|
      format.json { render json: { error: 'Only developers can write blog posts.' }, status: :forbidden }
      format.html { redirect_to root_path, alert: 'Only developers can write blog posts.' }
    end
  end

  def set_post
    @post = BlogPost.find_by(id: params[:id])
    redirect_to blog_posts_path, alert: 'That post was not found.' unless @post
  end

  # published_at arrives as the editor's local datetime field; blank means
  # "now" when publishing (BlogPost#stamp_published_at).
  def post_params
    permitted = params.require(:blog_post).permit(:title, :slug, :excerpt, :body, :cover_image_url, :site, :status,
                                                  :published_at, :author_name)
    permitted[:published_at] = permitted[:published_at].presence && Time.zone.parse(permitted[:published_at]) if permitted.key?(:published_at)
    permitted
  end

  def saved_message
    if @post.scheduled?
      "Saved. “#{@post.title}” goes live on #{@post.published_at.strftime('%-d %b %Y at %-l:%M %p')}."
    elsif @post.live?
      "Published. “#{@post.title}” is live on the blog."
    else
      "Draft saved. Only developers can see it (Preview)."
    end
  end
end
