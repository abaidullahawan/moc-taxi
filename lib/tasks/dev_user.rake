# Creates a local development login. Dev environment only.
#
# Usage:
#   DEV_EMAIL=you@example.com DEV_PASSWORD='...' bin/rails dev:create_user
#
# Optional:
#   DEV_ROLE=developer        # developer | super_admin | admin | staff | ...
#   DEV_COMPANY=pos           # tenant suffix; must match a database.yml key
#
# Reads the password from the environment so it never lands in the repo or in
# shell history (leading space, or use `read -s`).
namespace :dev do
  desc 'Create a local development user with the given role'
  task create_user: :environment do
    unless Rails.env.development?
      abort "Refusing to run in #{Rails.env}. Development only."
    end

    email    = ENV.fetch('DEV_EMAIL')    { abort 'Set DEV_EMAIL' }
    password = ENV.fetch('DEV_PASSWORD') { abort 'Set DEV_PASSWORD' }
    role     = ENV.fetch('DEV_ROLE', 'developer').to_sym
    company  = ENV.fetch('DEV_COMPANY', 'pos')

    unless User.valid_roles.include?(role)
      abort "Unknown role #{role}. Valid: #{User.valid_roles.join(', ')}"
    end

    if password.length < 6
      abort 'Password must be at least 6 characters (Devise :validatable).'
    end

    user = User.find_or_initialize_by(email: email)
    user.assign_attributes(
      password:              password,
      password_confirmation: password,
      name:                  ENV.fetch('DEV_NAME', 'Local Developer'),
      user_name:             ENV.fetch('DEV_USERNAME', email.split('@').first),
      company_type:          company,
      roles:                 [role]
    )

    if user.save
      puts "#{user.new_record? ? 'Created' : 'Updated'} #{user.email}"
      puts "  role(s):      #{user.roles.join(', ')}"
      puts "  roles_mask:   #{user.roles_mask}"
      puts "  company_type: #{user.company_type}"
      puts "  password:     (as supplied via DEV_PASSWORD)"
    else
      abort "Failed: #{user.errors.full_messages.join(', ')}"
    end
  end
end
