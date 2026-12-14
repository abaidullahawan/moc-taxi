module Api
  # CRM user accounts for the Dayim mobile app's Settings → Team (super admins only).
  # Callers log in via POST /api/auth/login and send the token.
  #
  #   GET  /api/users/options   may this user create accounts, which roles, who can be a manager
  #   GET  /api/users           the caller's team (User#visible_team_member_ids, minus the caller),
  #                             with whether each can sign in (active) and the WhatsApp number
  #                             they send from. Super admins, admins and developers.
  #   POST /api/users           create an account
  #
  # Same rules as the web users page (V2::Zerobase::UsersController):
  #   - only a super admin creates accounts (#require_user_manager; super_admin? is also true
  #     for a system operator). Developers create users on the web, where they choose the
  #     owning super admin;
  #   - the new user is owned by the caller (created_by_id), which puts them in the caller's
  #     team, and gets the caller's company;
  #   - the role must be one the caller may assign (ApplicationHelper#assignable_roles_for),
  #     limited here to the roles that can use the app: admin, staff (Manager) and
  #     salesman (Agent);
  #   - "reports to" (manager_id) must be someone in the caller's team, as on Team members.
  # Default module permissions come from User#create_user_permission, as for a web-created user.
  class UsersApiController < ApplicationController
    include ApiTokenAuthenticatable
    api_token_auth only: %i[index create options]

    APP_ROLES = %i[admin staff salesman].freeze
    # The CRM's own labels for a Dealer company (users/partials/_users_table).
    DEALER_LABELS = { admin: 'Admin', staff: 'Manager', salesman: 'Agent' }.freeze

    before_action :require_user_manager!, only: %i[create]
    before_action :require_user_lister!, only: %i[index]

    # GET /api/users/options
    def options
      manager = user_manager?
      render json: {
        can_create: manager,
        roles: manager ? assignable_app_roles.map { |r| { value: r.to_s, label: role_label(r) } } : [],
        managers: manager ? manager_choices.map { |u| { id: u.id, name: u.name, role: role_label(primary_role(u)) } } : [],
        password_min_length: Devise.password_length.min
      }
    end

    # GET /api/users
    def index
      users = User.where(id: @current_api_user.visible_team_member_ids - [@current_api_user.id])
                  .order(:name).to_a
      managers = User.where(id: users.map(&:manager_id).compact.uniq).pluck(:id, :name).to_h
      render json: { users: users.map { |u| user_json(u, managers[u.manager_id]).merge(sync_fields(u)) } }
    end

    # POST /api/users
    #   { name, email, password, role, user_name?, phone?, manager_id? }
    def create
      name = params[:name].to_s.strip
      email = params[:email].to_s.strip.downcase
      user_name = params[:user_name].to_s.strip.presence
      role = params[:role].to_s.strip

      return invalid('name', 'Enter the person’s name.') if name.blank?
      return invalid('email', 'Enter a valid email address.') unless email.match?(Devise.email_regexp)
      if User.with_deleted.exists?(email: email)
        return invalid('email', 'An account with this email already exists (it may be archived).')
      end
      if user_name && User.with_deleted.exists?(user_name: user_name)
        return invalid('user_name', 'This username is taken.')
      end
      unless assignable_app_roles.map(&:to_s).include?(role)
        return invalid('role', 'Choose a role.', assignable_app_roles.map { |r| role_label(r) })
      end

      manager_id = nil
      if params[:manager_id].present?
        manager_id = params[:manager_id].to_i
        unless manager_choices.map(&:id).include?(manager_id)
          return invalid('manager_id', 'Choose who they report to from the list.')
        end
      end

      user = User.new(
        name: name, email: email, user_name: user_name, phone: params[:phone].to_s.strip.presence,
        password: params[:password].to_s, roles: [role.to_sym], manager_id: manager_id,
        created_by_id: @current_api_user.id,
        company_type: @current_api_user.company_type.presence || @api_company
      )

      PaperTrail.request.whodunnit = @current_api_user.id
      if user.save
        render json: { user: user_json(user, manager_id && User.find_by(id: manager_id)&.name) }, status: :created
      else
        field = (user.errors.attribute_names & %i[password email name]).first
        render json: { error: 'invalid', field: field&.to_s, message: user.errors.full_messages.to_sentence,
                       errors: user.errors.full_messages }, status: :unprocessable_entity
      end
    rescue ActiveRecord::RecordNotUnique
      invalid('email', 'An account with this email or username already exists.')
    end

    private

    def user_manager?
      @current_api_user.super_admin?
    end

    # The team list: also for admins and developers, who sync agents into
    # another app but do not create accounts here.
    def require_user_lister!
      user = @current_api_user
      return if user.super_admin? || user.admin? || user.developer?

      render json: { error: 'not_permitted', message: 'Only an admin can list user accounts.' }, status: :forbidden
    end

    # active: the account can sign in (not archived or locked).
    # whatsapp_number: the company number they send WhatsApp from
    # (WhatsappNumber.pick_for), null when the company has none.
    def sync_fields(user)
      number = WhatsappNumber.pick_for(company_whatsapp_numbers, user)
      {
        active: user.deleted_at.nil? && user.locked_at.nil?,
        whatsapp_number: number&.phone,
        whatsapp_number_label: number&.label
      }
    end

    # Read only: WhatsappNumber.for_company would file a default number.
    def company_whatsapp_numbers
      @company_whatsapp_numbers ||= begin
        company = Thread.current[:ar_connection_key].to_s.presence || Rails.env
        WhatsappNumber.for_company_key(company).to_a.sort_by { |n| [n.is_default? ? 0 : 1, n.id] }
      end
    end

    def require_user_manager!
      return if user_manager?

      render json: { error: 'not_permitted', message: 'Only a super admin can manage user accounts.' },
             status: :forbidden
    end

    # The web helper's rule (developer/system operator: all but developer; super admin: all but
    # developer and super admin), narrowed to the roles that can use the app.
    def assignable_app_roles
      allowed = if @current_api_user.developer? || @current_api_user.system_operator?
                  User.valid_roles - %i[developer]
                elsif @current_api_user.super_admin?
                  User.valid_roles - %i[developer super_admin]
                else
                  []
                end
      APP_ROLES & allowed
    end

    # Admins and managers in the caller's team, plus the caller.
    def manager_choices
      @manager_choices ||= User.where(id: @current_api_user.visible_team_member_ids)
                               .order(:name).to_a
                               .select { |u| u.id == @current_api_user.id || u.admin? || u.staff? }
    end

    def dealer?
      PosSetting.first&.sys_type == 'Dealer'
    end

    def role_label(role)
      return nil if role.nil?

      dealer? ? DEALER_LABELS.fetch(role.to_sym, role.to_s.humanize) : role.to_s.humanize
    end

    def primary_role(user)
      Array(user.roles).first
    end

    def invalid(field, message, allowed = nil)
      body = { error: 'invalid', field: field, message: message }
      body[:allowed] = allowed if allowed
      render json: body, status: :unprocessable_entity
    end

    def user_json(user, manager_name)
      role = primary_role(user)
      {
        id: user.id,
        name: user.name,
        email: user.email,
        user_name: user.user_name.presence,
        phone: user.phone.presence,
        role: role&.to_s,
        role_label: role_label(role),
        manager_id: user.manager_id,
        manager_name: manager_name,
        created_at: user.created_at&.iso8601,
        last_sign_in_at: user.last_sign_in_at&.iso8601
      }
    end
  end
end
