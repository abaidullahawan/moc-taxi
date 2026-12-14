# frozen_string_literal: true

# The System Operator > New company form: a tenant company and its first
# super-admin user. Not a table -- a company is a database of its own plus the
# rows that point at it in the central database (the owner's
# users.company_type and a Subscription). See TenantProvisioner for the build.
class NewCompany
  include ActiveModel::Model
  include ActiveModel::Attributes

  attribute :name, :string
  attribute :company_type, :string
  attribute :sys_type, :string, default: 'POS'
  attribute :owner_name, :string
  attribute :owner_user_name, :string
  attribute :owner_email, :string
  attribute :owner_password, :string
  attribute :add_to_switcher, :boolean, default: true

  validates :name, presence: true, length: { maximum: 100 }
  validates :company_type, presence: true
  validates :company_type, format: { with: TenantRegistry::KEY_FORMAT,
                                     message: 'must start with a letter and use only lowercase letters, digits and _ (2–30 characters)' },
                           allow_blank: true
  validates :sys_type, inclusion: { in: ->(_) { PosSetting.sys_types.keys } }
  validates :owner_name, :owner_user_name, :owner_email, :owner_password, presence: true
  validates :owner_email, format: { with: URI::MailTo::EMAIL_REGEXP }, allow_blank: true
  validates :owner_password, length: { in: 6..128 }, allow_blank: true
  validate :company_type_is_free
  validate :owner_is_free

  # Error messages use the form's labels.
  HUMAN_NAMES = { 'company_type' => 'Company key', 'sys_type' => 'System type',
                  'owner_user_name' => 'Owner username' }.freeze

  def self.human_attribute_name(attribute, options = {})
    HUMAN_NAMES[attribute.to_s] || super
  end

  def company_type=(value)
    super(value.to_s.strip.downcase.presence)
  end

  def owner_email=(value)
    super(value.to_s.strip.presence)
  end

  def owner_user_name=(value)
    super(value.to_s.strip.presence)
  end

  def database_name
    TenantRegistry.database_name_for(company_type) if company_type.present?
  end

  # Creates the owner and the (inactive) subscription, registers the database
  # and starts the build. Undoes the central-database rows if registering
  # fails, so a corrected form can be submitted again.
  def provision!(creator)
    return false unless valid?

    owner = nil
    subscription = nil
    begin
      owner = User.new(name: owner_name, user_name: owner_user_name, email: owner_email,
                       password: owner_password, password_confirmation: owner_password,
                       company_type: company_type, created_by_id: creator.id,
                       roles_mask: User.mask_for(:super_admin))
      unless owner.save
        owner.errors.full_messages.each { |m| errors.add(:base, "Owner: #{m}") }
        return false
      end

      subscription = Subscription.find_or_create_by!(company_type: company_type)
      subscription.update!(status: :inactive)

      TenantProvisioner::Status.write(company_type, {
        'company_type' => company_type, 'name' => name, 'sys_type' => sys_type,
        'database' => database_name, 'owner_id' => owner.id, 'owner_email' => owner.email,
        'created_by_id' => creator.id, 'created_by' => creator.email,
        'add_to_switcher' => add_to_switcher, 'state' => 'queued', 'done_steps' => [],
        'created_at' => Time.current.iso8601, 'updated_at' => Time.current.iso8601
      })
      TenantRegistry.register!(company_type, created_by: creator.email)
    rescue StandardError => e
      owner&.really_destroy! if owner&.persisted?
      subscription&.destroy
      FileUtils.rm_f(TenantProvisioner::Status.path(company_type))
      errors.add(:base, "Could not register the company: #{e.message}")
      return false
    end

    TenantProvisioner.start!(company_type)
    true
  end

  private

  def company_type_is_free
    return if company_type.blank? || errors.include?(:company_type)

    if TenantRegistry::RESERVED.include?(company_type)
      errors.add(:company_type, 'is reserved')
    elsif TenantRegistry.registered?(company_type)
      errors.add(:company_type, "already has a #{TenantRegistry.env_key(company_type)} entry in config/database.yml")
    elsif TenantProvisioner::Status.exists?(company_type)
      errors.add(:company_type, 'was already provisioned from this page')
    elsif database_exists?
      errors.add(:company_type, "is taken: the database #{database_name} already exists")
    elsif User.with_deleted.exists?(company_type: company_type) || Subscription.exists?(company_type: company_type)
      errors.add(:company_type, 'is already used by another company')
    end
  end

  def owner_is_free
    if owner_email.present? && User.with_deleted.where('LOWER(email) = ?', owner_email.strip.downcase).exists?
      errors.add(:owner_email, 'is already used by another account')
    end
    if owner_user_name.present? && User.with_deleted.exists?(user_name: owner_user_name.strip)
      errors.add(:owner_user_name, 'is already used by another account')
    end
  end

  def database_exists?
    conn = User.connection
    conn.select_value(
      "SELECT 1 FROM information_schema.schemata WHERE schema_name = #{conn.quote(database_name)}"
    ).present?
  end
end
