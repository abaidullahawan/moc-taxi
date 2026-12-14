# frozen_string_literal: true

# Developer Tools → Client profiles: the businesses the product sites show at
# /clients (ClientProfile, ClientsController). Developers only.
#
#   GET    index     every profile, drafts included, with a site/status filter
#   GET    new/edit  the editor: details, location, social links, logo and
#                    cover uploads, the story in Markdown with a live preview
#   POST   create, PATCH update, DELETE destroy
#   POST   preview   JSON { html: } for the story's preview pane
#   POST   images    an uploaded photo (params[:file]), saved under
#                    public/uploads/clients (inside the Capistrano-linked
#                    public/uploads, so it survives deploys); JSON { url: }
class ClientProfilesController < ApplicationController
  before_action :require_developer
  before_action :set_client, only: %i[edit update destroy]

  IMAGE_TYPES = BlogPostsController::IMAGE_TYPES
  MAX_IMAGE = 5.megabytes
  UPLOAD_DIR = 'uploads/clients'

  def index
    @site = params[:site].presence_in(ClientProfile::SITES.keys)
    @status = params[:status].presence_in(ClientProfile::STATUSES)
    scope = ClientProfile.in_order
    scope = scope.where(site: @site) if @site
    scope = scope.where(status: @status) if @status
    @clients = scope.to_a
    @counts = ClientProfile.group(:status).count
  end

  def new
    @client = ClientProfile.new(site: 'all', status: 'draft')
  end

  def create
    @client = ClientProfile.new(client_params.merge(created_by_id: current_user.id, updated_by_id: current_user.id))
    if @client.save
      redirect_to edit_client_profile_path(@client), notice: saved_message
    else
      render :new, status: :unprocessable_entity
    end
  end

  def edit; end

  def update
    if @client.update(client_params.merge(updated_by_id: current_user.id))
      redirect_to edit_client_profile_path(@client), notice: saved_message
    else
      render :edit, status: :unprocessable_entity
    end
  end

  def destroy
    @client.destroy!
    redirect_to client_profiles_path, notice: "“#{@client.name}” was deleted."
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
      format.json { render json: { error: 'Only developers can edit client profiles.' }, status: :forbidden }
      format.html { redirect_to root_path, alert: 'Only developers can edit client profiles.' }
    end
  end

  def set_client
    @client = ClientProfile.find_by(id: params[:id])
    redirect_to client_profiles_path, alert: 'That client was not found.' unless @client
  end

  def client_params
    params.require(:client_profile).permit(
      :name, :slug, :tagline, :industry, :summary, :body, :logo_url, :cover_image_url, :website_url,
      :location, :map_url, :services, :client_since, :quote, :quote_name, :quote_role,
      :site, :status, :featured, :position, social_links: ClientProfile::SOCIAL_PLATFORMS.keys
    )
  end

  def saved_message
    if @client.live?
      "Published. “#{@client.name}” is on the clients page."
    else
      'Draft saved. Only developers can see it (Preview).'
    end
  end
end
