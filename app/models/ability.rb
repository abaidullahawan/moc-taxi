class Ability
  include CanCan::Ability

  def initialize(user)
    if user.present?
      super_admin_rules(user) if user.super_admin?
      shared_rules(user)
      user_rules(user)
      staff_rules(user) if user.staff?
      admin_rules(user) if user.admin?
      salesman_rules(user) if user.salesman?
      developer_rules(user) if user.developer?
      visitor_rules(user) if user.visitor?
      editor_rules(user) if user.editor?
      document_management_rules(user)
      can :index, User
      # Your OWN record: view and edit it (the sidebar "Profile" entry), but do
      # NOT delete it. :destroy was in this list, so any role could delete its
      # own login -- and because this rule runs LAST it overrode the role-level
      # `cannot` below, making an admin's self-delete allowed. Deleting user
      # accounts is a super admin / developer action; those roles get it from
      # `can :manage, :all` in their own rules, which run before this.
      can [:show, :edit, :update], User, :id => user.id
      # Re-assert the restriction for roles that must not manage OTHER users.
      # It has to come after the self-grant above, which is unconditional.
      unless user.super_admin? || user.developer? || user.system_operator?
        cannot [:create, :new], User
        cannot [:destroy], User
        # A hash condition, NOT a block: `cannot ... do |target|` cannot be
        # turned into SQL, so it makes User.accessible_by(ability, :edit) raise
        # CanCan::Error -- which load_and_authorize_resource can reach.
        # `id: {'!=' => ...}` is not valid CanCan either, so this re-grants the
        # narrow case after a blanket deny instead.
        cannot [:edit, :update], User
        can [:edit, :update], User, id: user.id
      end
    end
  end

  def visitor_rules(user)
    can :read, :all
  end

  def editor_rules(user)
    can :view, :all
    can :update, Compaign
    can :update, CompaignEntry
  end

  # for both users and visitors:
  def shared_rules(user)
    can :read, User
    can :read, Product
  end

  def user_rules(user)
    can :read, Product
    can :add, :all
  end

  def staff_rules(user)
    can :view, :all
    can :add, :all
    can :update, Product
    can :update, Compaign
    can :update, CompaignEntry
  end

  def salesman_rules(user)
    can :read, Product
    can :view, :SysUser
    can :add, :SysUser
    can :update, Compaign
    can :update, CompaignEntry
  end

  def admin_rules(user)
    can :add, :all
    can :view, :all
    can :update, :all
    # ...but NOT other user accounts. `can :update, :all` above covered User too,
    # so an admin could edit any account -- including its roles_mask, i.e. grant
    # itself or anyone else super admin. Creating users is already denied (no
    # `can :create, User` anywhere); this closes the matching edit path.
    # Line 17 in the initializer re-grants update on the admin's OWN record, and
    # runs after this, so editing your own profile still works.
    cannot [:update, :destroy], User
    can :update, Compaign
    can :update, CompaignEntry
  end

  def super_admin_rules(user)
    can :manage, :all
    can :view, :all
    can :destroy, :all
    can :update, Compaign
    can :update, CompaignEntry
  end

  def developer_rules(user)
    can :manage, :all
    can :view, :all
    can :destory, :all
    can :update, Compaign
    can :update, CompaignEntry
  end

  def team_member_rules(user)
    can :manage, :all
    can :view, :all
    can :destory, :all
    can :update, Compaign
    can :update, CompaignEntry
  end

  def document_management_rules(user)
    can :manage, Contract if user.developer? || user.super_admin? || user.admin?
    can :manage, ContractType if user.developer? || user.super_admin? || user.admin?

    if user.staff?
      can [:index, :show, :new, :create, :edit, :update, :destroy], Contract
      can [:index, :show, :new, :create, :edit, :update, :destroy], ContractType
    end

    if user.salesman?
      can [:index, :show, :new, :create, :edit, :update], Contract
      can [:index, :show, :new, :create, :edit, :update], ContractType
    end

    if user.team_member?
      can [:index, :show, :new, :create, :edit, :update], Contract
      can [:index, :show, :new, :create, :edit, :update], ContractType
    end

    if user.visitor?
      can [:index, :show], Contract
      can [:index, :show], ContractType
    end

    if user.editor?
      can [:index, :show, :new, :create, :edit, :update], Contract
      can [:index, :show, :new, :create, :edit, :update], ContractType
    end
  end

  private

  # def user_has_accepted_investments_in?(user, campaign)
  #   campaign.accepted_investors.where(id: user.id).any?
  # end

end
