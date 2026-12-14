# CRM demo data: the lead/contact/follow-up side of the app that db/demo_seed.rb
# and db/demo_seed_extra.rb do not touch (they only fill the POS/trading tables).
#
#   bundle exec rails runner db/demo_seed_crm.rb
#   (or via db/demo_seed_all.rb, which handles tenant switching)
#
# The CRM screens are driven by SysUser rows flagged `for_crms` whose `cms_data`
# JSON holds source / category / client_status / client_type / project_name /
# deal_status. The dropdown vocabulary for those keys lives in
# PosSetting#extra_settings, so this seed reads it from there rather than
# hardcoding it - point it at a different tenant and the demo rows still match
# that tenant's configured options.
#
# Rows are tagged DEMO (code prefix or comment) so they can be deleted in one
# pass. Every block is skipped when its rows already exist, so re-running is safe.

rng   = Random.new(7)
today = Date.current
now   = Time.current

setting = PosSetting.first
extra   = setting&.extra_settings || {}

def option(extra, key, fallback)
  list = extra[key]
  list.is_a?(Array) && list.any? ? list : fallback
end

sources        = option(extra, 'source',        ['Website', 'Facebook', 'Reference', 'Walk In', 'Others'])
categories     = option(extra, 'category',      ['Residential-Plot', 'Commercial-Shop', 'Rental-Office'])
client_types   = option(extra, 'client_type',   ['Buyer', 'Seller', 'Dealer'])
client_states  = option(extra, 'client_status', ['Cold Lead', 'Warm Lead', 'Hot Lead'])
projects       = option(extra, 'project_name',  ['Lahore Smart City', 'DHA Lahore', 'Etihad Town'])
deal_types     = option(extra, 'deal',          ['Fresh Booking', 'Transfer', 'Seller Free'])
# The CRM dashboard KPIs count these three literals, so make sure they occur
# alongside whatever status list the tenant configured.
deal_states    = (option(extra, 'deal_status', ['New Lead', 'Follow Up', 'Visit']) +
                  ['Closed', 'Dead', 'In Process']).uniq

# Leads are assigned to real users, which live in the central database - a
# tenant DB has an empty `users` table. Lead validates assigned_to_id against
# the User connection, so only use ids that actually resolve there.
tenant   = RequestStore.store[:company_type]
owner    = User.find_by(company_type: tenant) if tenant.present?
owner  ||= User.order(:id).first
owner_id = owner&.id
# Only the owner and the users it created - pulling in User.first(n) would hand
# this tenant's leads to super admins of other tenants.
staff_user_ids = ([owner_id] + User.where(created_by_id: owner_id).order(:id).pluck(:id)).compact.uniq
staff_user_ids = User.order(:id).limit(4).pluck(:id) if staff_user_ids.empty?
raise 'No users in the central database - cannot assign CRM rows' if staff_user_ids.empty?
puts "  assigning CRM rows to user ids #{staff_user_ids.inspect} (owner ##{owner_id} #{owner&.user_name})"

first_names = %w[Ahmed Bilal Usman Fatima Ayesha Hassan Zainab Kamran Nadia Owais
                 Rabia Saad Tariq Uzma Waqar Yasir Zara Adnan Hina Junaid]
last_names  = %w[Khan Malik Sheikh Butt Chaudhry Qureshi Farooq Raza Siddiqui Javed]
def person(rng, first_names, last_names)
  "#{first_names.sample(random: rng)} #{last_names.sample(random: rng)}"
end
def mobile(rng)
  format('03%02d-%07d', rng.rand(0..49), rng.rand(1_000_000..9_999_999))
end

# ------------------------------------------------------------------ Lookups
puts '== CRM lookup tables =='
{ LeadSource => sources, LeadStatus => deal_states, LeadProject => projects,
  ClientStatus => client_states, DealType => deal_types,
  TaskType => ['Call', 'Meeting', 'Site Visit', 'Email', 'Documentation'] }.each do |model, titles|
  titles.each_with_index do |title, i|
    model.find_or_create_by!(title: title) do |r|
      r.code = "DEMO-#{model.name.upcase[0, 3]}#{format('%02d', i + 1)}"
    end
  end
  puts "  #{model.table_name}: #{model.count}"
end

if Project.where("code LIKE 'DEMO-%'").none?
  projects.first(8).each_with_index do |name, i|
    Project.create!(name: name, code: format('DEMO-PRJ%02d', i + 1), comment: 'DEMO')
  end
end
puts "  projects: #{Project.count}"

country_id = Country.first&.id
city_ids   = City.pluck(:id)
user_type_id = UserType.first&.id

# --------------------------------------------------------------- CRM clients
# for_crms marks a SysUser as a CRM lead rather than a trading account; the CRM
# index, its charts and the dashboard KPIs all read this set.
puts '== CRM clients (sys_users.for_crms) =='
if SysUser.where("code LIKE 'DEMO-CRM%'").none?
  90.times do |i|
    created = (now - rng.rand(0..150).days).change(hour: rng.rand(9..19), min: rng.rand(0..59))
    status  = deal_states.sample(random: rng)
    # Weight the pipeline so the KPI tiles are not a flat distribution.
    status  = 'In Process' if rng.rand < 0.25
    status  = 'Closed'     if rng.rand < 0.15
    sys_user = SysUser.create!(
      code: format('DEMO-CRM%03d', i + 1),
      name: person(rng, first_names, last_names),
      father: person(rng, first_names, last_names),
      cnic: format('3520%d-%07d-%d', rng.rand(0..9), rng.rand(1_000_000..9_999_999), rng.rand(0..9)),
      occupation: ['Business', 'Salaried', 'Overseas', 'Doctor', 'Engineer'].sample(random: rng),
      user_type_id: user_type_id,
      user_group: 'Customer',
      status: 'Active',
      for_crms: true,
      credit_status: staff_user_ids.sample(random: rng),   # = assigned user id
      opening_balance: 0,
      created_at: created, updated_at: created,
      cms_data: {
        'source' => sources.sample(random: rng),
        'category' => categories.sample(random: rng),
        'client_type' => client_types.sample(random: rng),
        'client_status' => client_states.sample(random: rng),
        'project_name' => projects.sample(random: rng),
        'deal_status' => status
      }
    )
    sys_user.create_contact!(
      mobile: mobile(rng), email: "demo.crm#{i + 1}@example.com",
      address: "House #{rng.rand(1..400)}, Block #{('A'..'H').to_a.sample(random: rng)}",
      country_id: country_id, city_id: city_ids.sample(random: rng),
      status: 'Current', comment: 'DEMO', created_at: created, updated_at: created
    )
  end
  puts "  created 90"
else
  puts '  already present, skipping'
end
crm_ids = SysUser.where("code LIKE 'DEMO-CRM%'").pluck(:id)

# --------------------------------------------------------------------- Leads
puts '== Leads =='
if Lead.where("code LIKE 'DEMO-LEAD%'").none?
  source_ids  = LeadSource.pluck(:id)
  status_ids  = LeadStatus.pluck(:id)
  project_ids = LeadProject.pluck(:id)
  cstatus_ids = ClientStatus.pluck(:id)
  dtype_ids   = DealType.pluck(:id)
  60.times do |i|
    created = (now - rng.rand(0..120).days).change(hour: rng.rand(9..19), min: rng.rand(0..59))
    assigned = rng.rand < 0.8 ? staff_user_ids.sample(random: rng) : nil
    lead = Lead.create!(
      code: format('DEMO-LEAD%03d', i + 1),
      name: person(rng, first_names, last_names),
      father: person(rng, first_names, last_names),
      cnic: format('3520%d-%07d-%d', rng.rand(0..9), rng.rand(1_000_000..9_999_999), rng.rand(0..9)),
      occupation: ['Business', 'Salaried', 'Overseas'].sample(random: rng),
      lead_source_id: source_ids.sample(random: rng),
      lead_status_id: status_ids.sample(random: rng),
      lead_project_id: project_ids.sample(random: rng),
      client_status_id: cstatus_ids.sample(random: rng),
      deal_type_id: dtype_ids.sample(random: rng),
      assigned_to_id: assigned,
      assigned_at: assigned ? created : nil,
      created_at: created, updated_at: created,
      # Lead#lead_cms_data only downcases on update, so store the queried form.
      cms_data: {
        'source' => sources.sample(random: rng).downcase,
        'category' => categories.sample(random: rng).downcase,
        'client_status' => client_states.sample(random: rng),
        'deal_status' => deal_states.sample(random: rng).downcase
      }
    )
    lead.create_contact!(
      mobile: mobile(rng), email: "demo.lead#{i + 1}@example.com",
      address: "Street #{rng.rand(1..60)}, Sector #{('A'..'F').to_a.sample(random: rng)}",
      country_id: country_id, city_id: city_ids.sample(random: rng),
      status: 'Current', comment: 'DEMO', created_at: created, updated_at: created
    )
  end
  puts '  created 60'
else
  puts '  already present, skipping'
end
lead_ids = Lead.where("code LIKE 'DEMO-LEAD%'").pluck(:id)

# ----------------------------------------------------------------- Follow-ups
# The dashboard counts FollowUp.where(created_at: today) for its "today" tile,
# so deliberately drop a slice of these on the current date.
puts '== Follow-ups =='
if FollowUp.where(comment: 'DEMO').none?
  task_type_ids = TaskType.pluck(:id)
  rows = []
  220.times do |i|
    on_lead = rng.rand < 0.5 && lead_ids.any?
    created = i < 12 ? now.change(hour: rng.rand(9..17)) : now - rng.rand(1..90).days
    rows << FollowUp.new(
      followable_type: on_lead ? 'Lead' : 'SysUser',
      followable_id: on_lead ? lead_ids.sample(random: rng) : crm_ids.sample(random: rng),
      reminder_type: on_lead ? 'Lead' : 'CRM',
      task_type_id: task_type_ids.sample(random: rng),
      priority: %w[Low Medium High].sample(random: rng),
      assigned_to_id: staff_user_ids.sample(random: rng),
      created_by: staff_user_ids.sample(random: rng),
      date: created + rng.rand(1..14).days,
      is_read: rng.rand < 0.6,
      is_complete: rng.rand < 0.45,
      comment: 'DEMO',
      created_at: created, updated_at: created
    )
  end
  rows.each(&:save!)
  puts "  created #{rows.size}"
else
  puts '  already present, skipping'
end

# --------------------------------------------------------------------- Notes
puts '== Notes =='
if Note.where("code LIKE 'DEMO-%'").none?
  texts = ['Client asked for a corner plot, budget 1.2 crore.',
           'Callback requested after Eid.',
           'Visited site with family, liked block C.',
           'Wants installment plan over 3 years.',
           'Comparing with a competitor project, follow up in a week.',
           'Documents shared over WhatsApp.']
  120.times do |i|
    on_lead = rng.rand < 0.5 && lead_ids.any?
    created = now - rng.rand(0..90).days
    Note.create!(code: format('DEMO-NOTE%03d', i + 1),
                 message: texts.sample(random: rng),
                 notable_type: on_lead ? 'Lead' : 'SysUser',
                 notable_id: on_lead ? lead_ids.sample(random: rng) : crm_ids.sample(random: rng),
                 assigned_to_id: staff_user_ids.sample(random: rng),
                 created_by: staff_user_ids.sample(random: rng),
                 created_at: created, updated_at: created)
  end
  puts '  created 120'
else
  puts '  already present, skipping'
end

# ----------------------------------------------------------------- Call logs
puts '== Call logs =='
if CallLog.where("notes LIKE 'DEMO%'").none?
  140.times do |i|
    called = now - rng.rand(0..60).days - rng.rand(0..10).hours
    on_lead = rng.rand < 0.5 && lead_ids.any?
    CallLog.create!(
      caller_name: person(rng, first_names, last_names),
      phone_number: mobile(rng),
      call_type: %w[INCOMING OUTGOING MISSED].sample(random: rng),
      duration: rng.rand(0..900),
      notes: "DEMO call #{i + 1}",
      called_at: called,
      user_id: staff_user_ids.sample(random: rng),
      lead_id: on_lead ? lead_ids.sample(random: rng) : nil,
      sys_user_id: on_lead ? nil : crm_ids.sample(random: rng),
      created_at: called, updated_at: called
    )
  end
  puts '  created 140'
else
  puts '  already present, skipping'
end

# ----------------------------------------------------------------- Campaigns
puts '== Campaigns =='
if Compaign.where("code LIKE 'DEMO-%'").none?
  [['Spring Property Expo', 60], ['Ramzan Booking Offer', 45],
   ['Overseas Investors Drive', 35], ['Facebook Lead Ads - Q3', 80]].each_with_index do |(title, entries), i|
    campaign = Compaign.create!(title: title, code: format('DEMO-CMP%02d', i + 1), comment: 'DEMO')
    entries.times do |j|
      CompaignEntry.create!(compaign_id: campaign.id, name: person(rng, first_names, last_names),
                            mobile: mobile(rng), phone: mobile(rng),
                            email: "demo.cmp#{i + 1}.#{j + 1}@example.com",
                            code: format('DEMO-CE%02d%03d', i + 1, j + 1), comment: 'DEMO')
    end
  end
  puts "  campaigns: #{Compaign.count}, entries: #{CompaignEntry.count}"
else
  puts '  already present, skipping'
end

# --------------------------------------------------------------------- Deals
puts '== Deals =='
if Deal.where("code LIKE 'DEMO-%'").none?
  staff_ids = Staff.pluck(:id)
  if staff_ids.any?
    25.times do |i|
      commission = rng.rand(25_000..350_000)
      Deal.create!(code: format('DEMO-DEAL%02d', i + 1),
                   deal_detail: "#{projects.sample(random: rng)} - #{categories.sample(random: rng)}",
                   comission: commission,
                   file_share: (commission * 0.1).round,
                   share: (commission * 0.4).round,
                   agent_earning: (commission * 0.5).round,
                   staff_id: staff_ids.sample(random: rng),
                   created_at: now - rng.rand(0..180).days)
    end
    puts '  created 25'
  else
    puts '  skipped (no staff - run db/demo_seed.rb first)'
  end
else
  puts '  already present, skipping'
end

# -------------------------------------------------------------- Sticky notes
puts '== Sticky notes =='
if StickyNote.where("code LIKE 'DEMO-%'").none?
  [['Chase pending files', 'Bank drafts for 3 bookings still not cleared.', '#fff3cd'],
   ['Team huddle', 'Monday 10am - pipeline review with sales team.', '#d1e7dd'],
   ['Expo follow-up', 'Call every lead tagged Spring Property Expo.', '#cfe2ff']].each_with_index do |(title, content, color), i|
    StickyNote.create!(code: format('DEMO-SN%02d', i + 1), title: title, content: content,
                       color_code: color, x_pos: 40 + i * 260, y_pos: 60, width: 240, height: 180,
                       user_id: owner_id)
  end
  puts '  created 3'
else
  puts '  already present, skipping'
end

puts
puts 'Done.'
puts "CRM clients: #{SysUser.where(for_crms: true).count}  Leads: #{Lead.count}  Contacts: #{Contact.count}"
puts "FollowUps: #{FollowUp.count} (today: #{FollowUp.where(created_at: Time.current.all_day).count})  Notes: #{Note.count}"
puts "CallLogs: #{CallLog.count}  Campaigns: #{Compaign.count}  Deals: #{Deal.count}"
