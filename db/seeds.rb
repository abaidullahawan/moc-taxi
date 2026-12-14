# tff_developer = User.create(name: "Developer", user_name: "developer", email: "developer@gmail.com", password: "devbox@123", roles_mask: 1)
# super_admin = User.create(name: "F99Admin", user_name: "f_99_super_admin", email: "f_99_super_admin@gmail.com", password: "devbox@123", roles_mask: 2, created_by_id: tff_developer.id, company_type: "batha")
User.create(name: "LMCAdmin", user_name: "lmc_admin", email: "lmc_admin@gmail.com", password: "lmc@123", roles_mask: 4, created_by_id: super_admin.id)
User.create(name: "FFAdmin", user_name: "f99_admin", email: "f99_admin@gmail.com", password: "f99@123", roles_mask: 4, created_by_id: super_admin.id)

Country.create(title: "Pakistan")
City.create(title: "Lahore")
ItemType.create(title: "default",code: "default")
ProductCategory.create(code: "default Category", title: "default Category")
ExpenseType.create(title: "Expense")
Account.create(title:'Company Cash')
PosSetting.create!(account_id:1,name:'New Company',expiry_date:(Date.today+360),sys_type:'POS')
UserType.create(title:"Normal")

Department.create(code: "D1",title:"D-1")
Department.create(code: "D2",title:"D-2")
Department.create(code: "D3",title:"D-3")
Department.create(code: "D4",title:"D-4")


# User.last(9).pluck(:id)
# UserPermission.where(user_id:User.last(9).pluck(:id)).update_all(is_hidden:false)
#
# developer = User.first
# super_admin = User.create(name: "NCitySuperAdmim", user_name: "nccity_super_admin", email: "nccity_super_admin@gmail.com", password: "nccity@123", roles_mask: 2, created_by_id: developer.id, company_type: "nccity")
# User.create(name: "nccityAdmin", user_name: "nccity_admin", email: "nccity_admin@gmail.com", password: "nccity@123", roles_mask: 4, created_by_id: super_admin.id)
# User.create(name: "nccityAdmin", user_name: "nccity_admin_2", email: "nccity_admin_2@gmail.com", password: "nccity@123", roles_mask: 4, created_by_id: super_admin.id)
# User.create(name: "nccityAdmin", user_name: "nccity_admin_3", email: "nccity_admin_3@gmail.com", password: "nccity@123", roles_mask: 4, created_by_id: super_admin.id)
# User.create(name: "nccityAdmin", user_name: "nccity_admin_4", email: "nccity_admin_4@gmail.com", password: "nccity@123", roles_mask: 4, created_by_id: super_admin.id)
# User.create(name: "nccityAdmin", user_name: "nccity_staff", email: "nccity_staff@gmail.com", password: "nccity@123", roles_mask: 4, created_by_id: super_admin.id)
# User.create(name: "nccityAdmin", user_name: "nccity_staff_2", email: "nccity_staff_2@gmail.com", password: "nccity@123", roles_mask: 4, created_by_id: super_admin.id)
# User.create(name: "nccityAdmin", user_name: "nccity_staff_3", email: "nccity_staff_3@gmail.com", password: "nccity@123", roles_mask: 4, created_by_id: super_admin.id)
# User.create(name: "nccityAdmin", user_name: "nccity_staff_4", email: "nccity_staff_4@gmail.com", password: "nccity@123", roles_mask: 4, created_by_id: super_admin.id)
#
#
#
# developer = User.first
# super_admin = User.create(name: "ArabianMallSuperAdmim", user_name: "am_super_admin", email: "am_super_admin@gmail.com", password: "am@123", roles_mask: 2, created_by_id: developer.id, company_type: "am")
# User.create(name: "amAdmin", user_name: "am_admin", email: "am_admin@gmail.com", password: "am@123", roles_mask: 4, created_by_id: super_admin.id)
# User.create(name: "amAdmin", user_name: "am_admin_2", email: "am_admin_2@gmail.com", password: "am@123", roles_mask: 4, created_by_id: super_admin.id)
# User.create(name: "amAdmin", user_name: "am_admin_3", email: "am_admin_3@gmail.com", password: "am@123", roles_mask: 4, created_by_id: super_admin.id)
# User.create(name: "amAdmin", user_name: "am_admin_4", email: "am_admin_4@gmail.com", password: "am@123", roles_mask: 4, created_by_id: super_admin.id)
# User.create(name: "amAdmin", user_name: "am_staff", email: "am_staff@gmail.com", password: "am@123", roles_mask: 4, created_by_id: super_admin.id)
# User.create(name: "amAdmin", user_name: "am_staff_2", email: "am_staff_2@gmail.com", password: "am@123", roles_mask: 4, created_by_id: super_admin.id)
# User.create(name: "amAdmin", user_name: "am_staff_3", email: "am_staff_3@gmail.com", password: "am@123", roles_mask: 4, created_by_id: super_admin.id)
# User.create(name: "amAdmin", user_name: "am_staff_4", email: "am_staff_4@gmail.com", password: "am@123", roles_mask: 4, created_by_id: super_admin.id)
#
# UserName/Email
# tff_admin
# tff_staff
# Password
# tff@123
#
# developer = User.first
# super_admin = User.create(name: "tffSuperAdmim", user_name: "tff_super_admin", email: "tff_super_admin@gmail.com", password: "tff@123", roles_mask: 2, created_by_id: developer.id, company_type: "tff")
# User.create(name: "tffAdmin", user_name: "tff_admin", email: "tff_admin@gmail.com", password: "tff@123", roles_mask: 4, created_by_id: super_admin.id)
# User.create(name: "amAdmin", user_name: "tff_admin_2", email: "tff_admin_2@gmail.com", password: "tff@123", roles_mask: 4, created_by_id: super_admin.id)
# User.create(name: "amAdmin", user_name: "tff_admin_3", email: "tff_admin_3@gmail.com", password: "tff@123", roles_mask: 4, created_by_id: super_admin.id)
# User.create(name: "amAdmin", user_name: "tff_admin_4", email: "tff_admin_4@gmail.com", password: "tff@123", roles_mask: 4, created_by_id: super_admin.id)
# User.create(name: "amAdmin", user_name: "tff_staff", email: "tff_staff@gmail.com", password: "tff@123", roles_mask: 4, created_by_id: super_admin.id)
# User.create(name: "amAdmin", user_name: "tff_staff_2", email: "tff_staff_2@gmail.com", password: "tff@123", roles_mask: 4, created_by_id: super_admin.id)
# User.create(name: "amAdmin", user_name: "tff_staff_3", email: "tff_staff_3@gmail.com", password: "tff@123", roles_mask: 4, created_by_id: super_admin.id)
# User.create(name: "amAdmin", user_name: "tff_staff_4", email: "tff_staff_4@gmail.com", password: "tff@123", roles_mask: 4, created_by_id: super_admin.id)

Country.create(title: "Pakistan")
City.create(title: "Lahore")
ItemType.create(title: "Default",code: "Default")
ProductCategory.create(code: "Default Category", title: "Default Category")
ExpenseType.create(title: "Expense")
Account.create(title:'Company Cash')
PosSetting.create!(account_id:1,name:'New Company',expiry_date:(Date.today+360),sys_type:'POS')
UserType.create(title:"Normal")

Department.create(code: "D1",title:"D-1")
Department.create(code: "D2",title:"D-2")
Department.create(code: "D3",title:"D-3")
Department.create(code: "D4",title:"D-4")




# developer = User.first
# super_admin = User.create(name: "subhan_coldSuperAdmim", user_name: "subhan_cold_super_admin", email: "subhan_cold_super_admin@gmail.com", password: "subhan_cold@123", roles_mask: 2, created_by_id: developer.id, company_type: "subhan_cold")
# User.create(name: "subhan_coldAdmin", user_name: "subhan_cold_admin", email: "subhan_cold_admin@gmail.com", password: "subhan_cold@123", roles_mask: 4, created_by_id: super_admin.id)
# User.create(name: "amAdmin", user_name: "subhan_cold_admin_2", email: "subhan_cold_admin_2@gmail.com", password: "subhan_cold@123", roles_mask: 4, created_by_id: super_admin.id)
# User.create(name: "amAdmin", user_name: "subhan_cold_admin_3", email: "subhan_cold_admin_3@gmail.com", password: "subhan_cold@123", roles_mask: 4, created_by_id: super_admin.id)
# User.create(name: "amAdmin", user_name: "subhan_cold_admin_4", email: "subhan_cold_admin_4@gmail.com", password: "subhan_cold@123", roles_mask: 4, created_by_id: super_admin.id)
# User.create(name: "amAdmin", user_name: "subhan_cold_staff", email: "subhan_cold_staff@gmail.com", password: "subhan_cold@123", roles_mask: 4, created_by_id: super_admin.id)
# User.create(name: "amAdmin", user_name: "subhan_cold_staff_2", email: "subhan_cold_staff_2@gmail.com", password: "subhan_cold@123", roles_mask: 4, created_by_id: super_admin.id)
# User.create(name: "amAdmin", user_name: "subhan_cold_staff_3", email: "subhan_cold_staff_3@gmail.com", password: "subhan_cold@123", roles_mask: 4, created_by_id: super_admin.id)
# User.create(name: "amAdmin", user_name: "subhan_cold_staff_4", email: "subhan_cold_staff_4@gmail.com", password: "subhan_cold@123", roles_mask: 4, created_by_id: super_admin.id)



# ks_tower_super_admin
# ks_tower@123




developer = User.first
super_admin = User.create(name: " Sheikh  Atif", user_name: "aazestate_super_admin", email: "aazestate_super_admin@gmail.com", password: "aazestate@123", roles_mask: 2, created_by_id: developer.id, company_type: "aazestate")
User.create(name: "Misbah ul Islam", user_name: "aazestate_admin", email: "aazestate_admin@gmail.com", password: "aazestate@123", roles_mask: 4, created_by_id: super_admin.id)
User.create(name: "Amir Ashraf", user_name: "aazestate_admin_2", email: "aazestate_admin_2@gmail.com", password: "aazestate@123", roles_mask: 4, created_by_id: super_admin.id)
User.create(name: "Hanan Ghurki", user_name: "aazestate_admin_3", email: "aazestate_admin_3@gmail.com", password: "aazestate@123", roles_mask: 4, created_by_id: super_admin.id)
User.create(name: "Muzammil Hussain", user_name: "aazestate_admin_4", email: "aazestate_admin_4@gmail.com", password: "aazestate@123", roles_mask: 4, created_by_id: super_admin.id)
User.create(name: "Sana Rameez", user_name: "aazestate_staff", email: "aazestate_staff@gmail.com", password: "aazestate@123", roles_mask: 4, created_by_id: super_admin.id)
User.create(name: "Muhammad Ali", user_name: "aazestate_staff_2", email: "aazestate_staff_2@gmail.com", password: "aazestate@123", roles_mask: 4, created_by_id: super_admin.id)
User.create(name: "Miss Nida Mehmood", user_name: "aazestate_staff_3", email: "aazestate_staff_3@gmail.com", password: "aazestate@123", roles_mask: 4, created_by_id: super_admin.id)
User.create(name: "Huma", user_name: "aazestate_staff_4", email: "aazestate_staff_4@gmail.com", password: "aazestate@123", roles_mask: 4, created_by_id: super_admin.id)
User.create(name: "Fazal", user_name: "aazestate_staff_5", email: "aazestate_staff_5@gmail.com", password: "aazestate@123", roles_mask: 4, created_by_id: super_admin.id)
User.create(name: "Hamza ashraf", user_name: "aazestate_staff_6", email: "aazestate_staff_6@gmail.com", password: "aazestate@123", roles_mask: 4, created_by_id: super_admin.id)
User.create(name: "Usman sheikh", user_name: "aazestate_staff_7", email: "aazestate_staff_7@gmail.com", password: "aazestate@123", roles_mask: 4, created_by_id: super_admin.id)



developer = User.first
super_admin = User.create(name: "ajwa_citySuperAdmim", user_name: "ajwa_city_super_admin", email: "ajwa_city_super_admin@gmail.com", password: "ajwa_city@123", roles_mask: 2, created_by_id: developer.id, company_type: "ajwa_city")
User.create(name: "ajwa_cityAdmin", user_name: "ajwa_city_admin", email: "ajwa_city_admin@gmail.com", password: "ajwa_city@123", roles_mask: 4, created_by_id: super_admin.id)
User.create(name: "amAdmin", user_name: "ajwa_city_admin_2", email: "ajwa_city_admin_2@gmail.com", password: "ajwa_city@123", roles_mask: 4, created_by_id: super_admin.id)
User.create(name: "amAdmin", user_name: "ajwa_city_admin_3", email: "ajwa_city_admin_3@gmail.com", password: "ajwa_city@123", roles_mask: 4, created_by_id: super_admin.id)
User.create(name: "amAdmin", user_name: "ajwa_city_admin_4", email: "ajwa_city_admin_4@gmail.com", password: "ajwa_city@123", roles_mask: 4, created_by_id: super_admin.id)
User.create(name: "amAdmin", user_name: "ajwa_city_staff", email: "ajwa_city_staff@gmail.com", password: "ajwa_city@123", roles_mask: 4, created_by_id: super_admin.id)
User.create(name: "amAdmin", user_name: "ajwa_city_staff_2", email: "ajwa_city_staff_2@gmail.com", password: "ajwa_city@123", roles_mask: 4, created_by_id: super_admin.id)
User.create(name: "amAdmin", user_name: "ajwa_city_staff_3", email: "ajwa_city_staff_3@gmail.com", password: "ajwa_city@123", roles_mask: 4, created_by_id: super_admin.id)
User.create(name: "amAdmin", user_name: "ajwa_city_staff_4", email: "ajwa_city_staff_4@gmail.com", password: "ajwa_city@123", roles_mask: 4, created_by_id: super_admin.id)



developer = User.first
super_admin = User.create(name: "ata_goat_ranchSuperAdmim", user_name: "ata_goat_ranch_super_admin", email: "ata_goat_ranch_super_admin@gmail.com", password: "ata_goat_ranch@123", roles_mask: 2, created_by_id: developer.id, company_type: "ata_goat_ranch")
User.create(name: "ata_goat_ranchAdmin", user_name: "ata_goat_ranch_admin", email: "ata_goat_ranch_admin@gmail.com", password: "ata_goat_ranch@123", roles_mask: 4, created_by_id: super_admin.id)
User.create(name: "amAdmin", user_name: "ata_goat_ranch_admin_2", email: "ata_goat_ranch_admin_2@gmail.com", password: "ata_goat_ranch@123", roles_mask: 4, created_by_id: super_admin.id)
User.create(name: "amAdmin", user_name: "ata_goat_ranch_admin_3", email: "ata_goat_ranch_admin_3@gmail.com", password: "ata_goat_ranch@123", roles_mask: 4, created_by_id: super_admin.id)
User.create(name: "amAdmin", user_name: "ata_goat_ranch_admin_4", email: "ata_goat_ranch_admin_4@gmail.com", password: "ata_goat_ranch@123", roles_mask: 4, created_by_id: super_admin.id)
User.create(name: "amAdmin", user_name: "ata_goat_ranch_staff", email: "ata_goat_ranch_staff@gmail.com", password: "ata_goat_ranch@123", roles_mask: 4, created_by_id: super_admin.id)
User.create(name: "amAdmin", user_name: "ata_goat_ranch_staff_2", email: "ata_goat_ranch_staff_2@gmail.com", password: "ata_goat_ranch@123", roles_mask: 4, created_by_id: super_admin.id)
User.create(name: "amAdmin", user_name: "ata_goat_ranch_staff_3", email: "ata_goat_ranch_staff_3@gmail.com", password: "ata_goat_ranch@123", roles_mask: 4, created_by_id: super_admin.id)
User.create(name: "amAdmin", user_name: "ata_goat_ranch_staff_4", email: "ata_goat_ranch_staff_4@gmail.com", password: "ajwa_city@123", roles_mask: 4, created_by_id: super_admin.id)



developer = User.first
super_admin = User.create(name: "pak_heightsSuperAdmim", user_name: "pak_heights_super_admin", email: "pak_heights_super_admin@gmail.com", password: "pak_heights@123", roles_mask: 2, created_by_id: developer.id, company_type: "pak_heights")
User.create(name: "pak_heightsAdmin", user_name: "pak_heights_admin", email: "pak_heights_admin@gmail.com", password: "pak_heights@123", roles_mask: 4, created_by_id: super_admin.id)
User.create(name: "pak_heightsAdmin", user_name: "pak_heights_admin_2", email: "pak_heights_admin_2@gmail.com", password: "pak_heights@123", roles_mask: 4, created_by_id: super_admin.id)
User.create(name: "pak_heightsAdmin", user_name: "pak_heights_admin_3", email: "pak_heights_admin_3@gmail.com", password: "pak_heights@123", roles_mask: 4, created_by_id: super_admin.id)
User.create(name: "pak_heightsAdmin", user_name: "pak_heights_admin_4", email: "pak_heights_admin_4@gmail.com", password: "pak_heights@123", roles_mask: 4, created_by_id: super_admin.id)
User.create(name: "pak_heightsStaff", user_name: "pak_heights_staff", email: "pak_heights_staff@gmail.com", password: "pak_heights@123", roles_mask: 4, created_by_id: super_admin.id)
User.create(name: "pak_heightsStaff", user_name: "pak_heights_staff_2", email: "pak_heights_staff_2@gmail.com", password: "pak_heights@123", roles_mask: 4, created_by_id: super_admin.id)
User.create(name: "pak_heightsStaff", user_name: "pak_heights_staff_3", email: "pak_heights_staff_3@gmail.com", password: "pak_heights@123", roles_mask: 4, created_by_id: super_admin.id)
User.create(name: "pak_heightsStaff", user_name: "pak_heights_staff_4", email: "pak_heights_staff_4@gmail.com", password: "ajwa_city@123", roles_mask: 4, created_by_id: super_admin.id)






developer = User.first
super_admin = User.create(name: "ks_homesSuperAdmim", user_name: "ks_homes_super_admin", email: "ks_homes_super_admin@gmail.com", password: "ks_homes@123", roles_mask: 2, created_by_id: developer.id, company_type: "ks_homes")
User.create(name: "ks_homesAdmin", user_name: "ks_homes_admin", email: "ks_homes_admin@gmail.com", password: "ks_homes@123", roles_mask: 4, created_by_id: super_admin.id)
User.create(name: "ks_homesAdmin", user_name: "ks_homes_admin_2", email: "ks_homes_admin_2@gmail.com", password: "ks_homes@123", roles_mask: 4, created_by_id: super_admin.id)
User.create(name: "ks_homesAdmin", user_name: "ks_homes_admin_3", email: "ks_homes_admin_3@gmail.com", password: "ks_homes@123", roles_mask: 4, created_by_id: super_admin.id)
User.create(name: "ks_homesAdmin", user_name: "ks_homes_admin_4", email: "ks_homes_admin_4@gmail.com", password: "ks_homes@123", roles_mask: 4, created_by_id: super_admin.id)
User.create(name: "ks_homesStaff", user_name: "ks_homes_staff", email: "ks_homes_staff@gmail.com", password: "ks_homes@123", roles_mask: 4, created_by_id: super_admin.id)
User.create(name: "ks_homesStaff", user_name: "ks_homes_staff_2", email: "ks_homes_staff_2@gmail.com", password: "ks_homes@123", roles_mask: 4, created_by_id: super_admin.id)
User.create(name: "ks_homesStaff", user_name: "ks_homes_staff_3", email: "ks_homes_staff_3@gmail.com", password: "ks_homes@123", roles_mask: 4, created_by_id: super_admin.id)
User.create(name: "ks_homesStaff", user_name: "ks_homes_staff_4", email: "ks_homes_staff_4@gmail.com", password: "ks_homes@123", roles_mask: 4, created_by_id: super_admin.id)



developer = User.first
super_admin = User.create(name: "w_towerSuperAdmim", user_name: "w_tower_super_admin", email: "w_tower_super_admin@gmail.com", password: "w_tower@123", roles_mask: 2, created_by_id: developer.id, company_type: "w_tower")
User.create(name: "w_towerAdmin", user_name: "w_tower_admin", email: "w_tower_admin@gmail.com", password: "w_tower@123", roles_mask: 4, created_by_id: super_admin.id)
User.create(name: "w_towerAdmin", user_name: "w_tower_admin_2", email: "w_tower_admin_2@gmail.com", password: "w_tower@123", roles_mask: 4, created_by_id: super_admin.id)
User.create(name: "w_towerAdmin", user_name: "w_tower_admin_3", email: "w_tower_admin_3@gmail.com", password: "w_tower@123", roles_mask: 4, created_by_id: super_admin.id)
User.create(name: "w_towerAdmin", user_name: "w_tower_admin_4", email: "w_tower_admin_4@gmail.com", password: "w_tower@123", roles_mask: 4, created_by_id: super_admin.id)
User.create(name: "w_towerStaff", user_name: "w_tower_staff", email: "w_tower_staff@gmail.com", password: "w_tower@123", roles_mask: 4, created_by_id: super_admin.id)
User.create(name: "w_towerStaff", user_name: "w_tower_staff_2", email: "w_tower_staff_2@gmail.com", password: "w_tower@123", roles_mask: 4, created_by_id: super_admin.id)
User.create(name: "w_towerStaff", user_name: "w_tower_staff_3", email: "w_tower_staff_3@gmail.com", password: "w_tower@123", roles_mask: 4, created_by_id: super_admin.id)
User.create(name: "w_towerStaff", user_name: "w_tower_staff_4", email: "w_tower_staff_4@gmail.com", password: "w_tower@123", roles_mask: 4, created_by_id: super_admin.id)



developer = User.first
super_admin = User.create(name: "supreme_homesSuperAdmim", user_name: "supreme_homes_super_admin", email: "supreme_homes_super_admin@gmail.com", password: "supreme_homes@123", roles_mask: 2, created_by_id: developer.id, company_type: "supreme_homes")
User.create(name: "supreme_homesAdmin", user_name: "supreme_homes_admin", email: "supreme_homes_admin@gmail.com", password: "supreme_homes@123", roles_mask: 4, created_by_id: super_admin.id)
User.create(name: "supreme_homesAdmin", user_name: "supreme_homes_admin_2", email: "supreme_homes_admin_2@gmail.com", password: "supreme_homes@123", roles_mask: 4, created_by_id: super_admin.id)
User.create(name: "supreme_homesAdmin", user_name: "supreme_homes_admin_3", email: "supreme_homes_admin_3@gmail.com", password: "supreme_homes@123", roles_mask: 4, created_by_id: super_admin.id)
User.create(name: "supreme_homesAdmin", user_name: "supreme_homes_admin_4", email: "supreme_homes_admin_4@gmail.com", password: "supreme_homes@123", roles_mask: 4, created_by_id: super_admin.id)
User.create(name: "supreme_homesStaff", user_name: "supreme_homes_staff", email: "supreme_homes_staff@gmail.com", password: "supreme_homes@123", roles_mask: 4, created_by_id: super_admin.id)
User.create(name: "supreme_homesStaff", user_name: "supreme_homes_staff_2", email: "supreme_homes_staff_2@gmail.com", password: "supreme_homes@123", roles_mask: 4, created_by_id: super_admin.id)
User.create(name: "supreme_homesStaff", user_name: "supreme_homes_staff_3", email: "supreme_homes_staff_3@gmail.com", password: "supreme_homes@123", roles_mask: 4, created_by_id: super_admin.id)
User.create(name: "supreme_homesStaff", user_name: "supreme_homes_staff_4", email: "supreme_homes_staff_4@gmail.com", password: "supreme_homes@123", roles_mask: 4, created_by_id: super_admin.id)



# System Operator — platform-level role (roles_mask 256) that manages monthly
# subscriptions for every tenant. Created by the developer with no company_type,
# since it sits above any single tenant: it connects to the primary DB and is
# exempt from the subscription gate (check_subscription).
developer = User.first
User.create(name: "System Operator", user_name: "system_operator", email: "system_operator@gmail.com", password: "system_operator@123", roles_mask: 256, created_by_id: developer.id)
