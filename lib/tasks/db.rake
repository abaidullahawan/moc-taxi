namespace :db do
  desc 'Drop, create, migrate then seed the development database'
  task reseed: ['db:drop', 'db:create', 'db:migrate', 'db:seed'] do
    puts 'Reseeding completed.'
  end

  desc "Run db migrations for additional database"
  task migrate: :environment do
    # Invoking rake db:migrate executes against the usual/default db
    # first, then this gets executed.
    all_db_configs   = Rails.configuration.database_configuration.select{|dbs| dbs.include?(Rails.env)}
    all_db_configs.each do |db_block, db_config|
      company_name = db_block.split(Rails.env)[1]
      puts company_name.to_s+' DB migration'
			if company_name.blank?
	      ActiveRecord::Base.establish_connection "#{Rails.env}".to_sym        
			else
				ActiveRecord::Base.establish_connection "#{Rails.env}#{company_name}".to_sym
			end
      migrations = if ActiveRecord.version.version >= '5.2'
        ActiveRecord::Migration.new.migration_context.migrations
      else
        ActiveRecord::Migrator.migrations('db/migrate')
      end
      ActiveRecord::MigrationContext.new(Rails.root.join('db', 'migrate'), ActiveRecord::SchemaMigration).migrate
    end
  end

  desc 'Backup database by mysqldump'
  task :backup, [:database]=> :environment do |t, args|
    ActiveRecord::Base.establish_connection "#{Rails.env}".to_sym
    puts "---------------------------------------------"
    puts User.first.extra_settings["db_backup_daily"]
    puts "---------------------------------------------"
    if args.database.present?
      company_name = args.database     
      if User.first.extra_settings["db_backup_daily"].include? company_name
        all_db_configs = Rails.configuration.database_configuration.select{|dbs| dbs.include?(Rails.env + '_')}       
        db_config=all_db_configs[Rails.env+'_'+company_name]
        # ApplicationRecord.dump_database! owns the path and the mysqldump
        # flags. The command that used to live here passed no password, so on
        # a server whose MySQL user needs one every run failed with "Access
        # denied" and still wrote a 20-byte empty .gz -- which then listed in
        # Database Backups as a restore point that would erase the tenant.
        ApplicationRecord.dump_database!(company_name, db_config)
        puts company_name.to_s+' DB Valid '
      else
        puts company_name.to_s+' DB Not Valid for BackUp'
      end
      
    else
      all_db_configs = Rails.configuration.database_configuration.select{|dbs| dbs.include?(Rails.env + '_')}

      all_db_configs.each do |db_block, db_config|
        company_name = db_block.split(Rails.env + '_')[1]
        puts "---------------------------------------------"
        puts company_name
        puts "---------------------------------------------"
        if User.first.extra_settings["db_backup_daily"].include? company_name
          # See the single-database branch above for why this is not a local
          # mysqldump line. Rescued per tenant: this is the nightly cron over
          # every database, and one unreachable tenant used to abort the run
          # for all the tenants after it.
          begin
            ApplicationRecord.dump_database!(company_name, db_config)
            puts company_name.to_s+' DB Valid '
          rescue StandardError => e
            puts "#{company_name} DB backup FAILED: #{e.message}"
          end
        else
          puts company_name.to_s+' DB Not Valid for BackUp'
        end
      end
    end
  end

  desc "Load testcron"
  task :stockcron => :environment do
    puts "Stock Dump at 12:00 PM Rake"
    all_db_configs   = Rails.configuration.database_configuration.select{|dbs| dbs.include?(Rails.env + '_')}
    all_db_configs.each do |db_block, db_config|
      database = db_block.split(Rails.env + '_')[1]
      ActiveRecord::Base.establish_connection "#{Rails.env}_#{database}".to_sym

      products=Product.pluck(:id,:stock,:cost,:sale)
      product_stock=Product.group(:id).sum(:stock)
      @date = DateTime.now
      sale=SaleItem.where(created_at: @date.to_date.beginning_of_day..@date.to_date.end_of_day,kind: 'Sale').group(:product_id).sum(:quantity)
      purchase=PurchaseItem.where(created_at: @date.to_date.beginning_of_day..@date.to_date.end_of_day,kind: 'Purchase').group(:product_id).sum(:quantity)
      nakasi=SalaryDetailProductQuantity.where(created_at: @date.to_date.beginning_of_day..@date.to_date.end_of_day).group(:product_id).sum(:quantity)
      if sale.present? && (purchase.present? || nakasi.present?)
        products.each do |product|
          # total_stock=(product_stock[product.first].to_f+purchase[product.first].to_f+nakasi[product.first].to_f)-sale[product.first].to_f
          total_stock=product_stock[product.first].to_f
          product_stock[product.first]=total_stock
          ProductStock.create(product_id: product.first, in_stock: purchase[product.first].to_f+nakasi[product.first].to_f, out_stock: sale[product.first].to_f,stock: total_stock, cost_price: product.third, sale_price: product.last, created_at: @date)
        end
      else
        products.each do |product|
          total_stock=product_stock[product.first].to_f
          ProductStock.create(product_id: product.first, in_stock: 0, out_stock: 0, stock: total_stock, cost_price: product.third, sale_price: product.last, created_at: @date)
        end
      end #if end
    end# databases end
  end #function End

  desc "Load filesend"
  task :filesend => :environment do
    all_db_configs = Rails.configuration.database_configuration.select{|dbs| dbs.include?(Rails.env + '_')}
    date_for_folder = Date.yesterday.to_s.gsub('-', '')
    file_path = []
    all_db_configs.each do |db_block, db_config|
      database = db_block.split(Rails.env + '_')[1]
      path_to_file = Dir[Rails.root.join("../../shared/db_backup/#{date_for_folder}/#{db_block.split(Rails.env + '_')[1]}/*").to_s][0]
      file_path << [db_block.split(Rails.env + '_')[1], path_to_file]
      file = File.open(path_to_file)
      db_backup_data = DbBackupFile.create(company_type: db_block, folder_date: Date.yesterday)
      db_backup_data.back_up_file.attach(io: file, filename: path_to_file.split('/').last)
      file_serice_url = "https://munshionclick.com/db_backup_files/#{db_backup_data.id}"
      ActiveRecord::Base.establish_connection "#{Rails.env}_#{database}".to_sym
      email_to = PosSetting.last&.email_to&.split(',')
      email_cc = PosSetting.last&.email_cc&.split(',')
      email_bcc = PosSetting.last&.email_bcc&.split(',')
      ReportMailer.db_backup_file_email(email_to, email_cc, email_bcc, db_block, file_serice_url, Date.yesterday).deliver
    end
  end

  desc "Load report_files_save"
  task report_files_save_daily: :environment do
    all_db_configs = Rails.configuration.database_configuration.select{ |dbs| dbs.include?(Rails.env + '_') }
    all_db_configs.each do |db_block, db_config|
      database = db_block.split(Rails.env + '_')[1]
      ActiveRecord::Base.establish_connection "#{Rails.env}_#{database}".to_sym
      reports = %w[chart-of-account sysuser-ledger-book staff-ledger-book sale purchase payment expense investment payable recieveable]
      reports.each do |a|
        ScheduledReportPdfJob.perform_later(database, a, 'daily', nil)
      end
    end
  end

  desc "Load report_files_save"
  task logs_files_save_daily: :environment do
    all_db_configs = Rails.configuration.database_configuration.select{ |dbs| dbs.include?(Rails.env + '_') }
    all_db_configs.each do |db_block, db_config|
      database = db_block.split(Rails.env + '_')[1]
      ActiveRecord::Base.establish_connection "#{Rails.env}_#{database}".to_sym
      reports = %w[sysuser-ledger-book staff-ledger-book sale purchase payment expense investment]
      reports.each do |a|
        ScheduledReportPdfJob.perform_later(database, a, 'daily', 'logs')
      end
    end
  end

  desc 'Load send_report_files'
  task send_report_files_daily: :environment do
    all_db_configs = Rails.configuration.database_configuration.select{ |dbs| dbs.include?(Rails.env + '_') }
    all_db_configs.each do |db_block, db_config|
      database = db_block.split(Rails.env + '_')[1]
      ActiveRecord::Base.establish_connection "#{Rails.env}_#{database}".to_sym
      email_to = PosSetting.last&.email_to&.split(',')
      email_cc = PosSetting.last&.email_cc&.split(',')
      email_bcc = PosSetting.last&.email_bcc&.split(',')
      date_for_folder = Date.yesterday.to_s.gsub('-', '')
      path_to_files = Dir[Rails.root.join("../../shared/reports/daily/#{date_for_folder}/#{database}/*").to_s]
      ReportMailer.send_report_files_email(email_to, email_cc, email_bcc, path_to_files, database, 'Daily', 'Report').deliver
      # remove_dir(Rails.root.join("../../shared/reports/daily/#{date_for_folder}/#{database}"))
    end
  end

  desc 'Load send_report_files'
  task send_logs_files_daily: :environment do
    all_db_configs = Rails.configuration.database_configuration.select{ |dbs| dbs.include?(Rails.env + '_') }
    all_db_configs.each do |db_block, db_config|
      database = db_block.split(Rails.env + '_')[1]
      ActiveRecord::Base.establish_connection "#{Rails.env}_#{database}".to_sym
      email_to = PosSetting.last&.email_to&.split(',')
      email_cc = PosSetting.last&.email_cc&.split(',')
      email_bcc = PosSetting.last&.email_bcc&.split(',')
      date_for_folder = Date.yesterday.to_s.gsub('-', '')
      path_to_files = Dir[Rails.root.join("../../shared/version_reports/daily/#{date_for_folder}/#{database}/*").to_s]
      ReportMailer.send_report_files_email(email_to, email_cc, email_bcc, path_to_files, database, 'Daily', 'Log').deliver
      # remove_dir(Rails.root.join("../../shared/version_reports/daily/#{date_for_folder}/#{database}"))
    end
  end

  desc "Load report_files_save"
  task report_files_save_weekly: :environment do
    all_db_configs = Rails.configuration.database_configuration.select{ |dbs| dbs.include?(Rails.env + '_') }
    all_db_configs.each do |db_block, db_config|
      database = db_block.split(Rails.env + '_')[1]
      ActiveRecord::Base.establish_connection "#{Rails.env}_#{database}".to_sym
      reports = %w[chart-of-account sysuser-ledger-book staff-ledger-book sale purchase payment expense investment payable recieveable]
      reports.each do |a|
        ScheduledReportPdfJob.perform_later(database, a, 'weekly', nil)
      end
    end
  end

  desc "Load report_files_save"
  task logs_files_save_weekly: :environment do
    all_db_configs = Rails.configuration.database_configuration.select{ |dbs| dbs.include?(Rails.env + '_') }
    all_db_configs.each do |db_block, db_config|
      database = db_block.split(Rails.env + '_')[1]
      ActiveRecord::Base.establish_connection "#{Rails.env}_#{database}".to_sym
      reports = %w[sysuser-ledger-book staff-ledger-book sale purchase payment expense investment]
      reports.each do |a|
        ScheduledReportPdfJob.perform_later(database, a, 'weekly', 'logs')
      end
    end
  end

  desc 'Load send_report_files'
  task send_report_files_weekly: :environment do
    all_db_configs = Rails.configuration.database_configuration.select{ |dbs| dbs.include?(Rails.env + '_') }
    all_db_configs.each do |db_block, db_config|
      database = db_block.split(Rails.env + '_')[1]
      ActiveRecord::Base.establish_connection "#{Rails.env}_#{database}".to_sym
      email_to = PosSetting.last&.email_to&.split(',')
      email_cc = PosSetting.last&.email_cc&.split(',')
      email_bcc = PosSetting.last&.email_bcc&.split(',')
      date_for_folder = Date.yesterday.to_s.gsub('-', '')
      path_to_files = Dir[Rails.root.join("../../shared/reports/weekly/#{date_for_folder}/#{database}/*").to_s]
      ReportMailer.send_report_files_email(email_to, email_cc, email_bcc, path_to_files, database, 'Weekly', 'Report').deliver
      # remove_dir(Rails.root.join("../../shared/reports/weekly/#{date_for_folder}/#{database}"))
    end
  end

  desc 'Load send_report_files'
  task send_logs_files_weekly: :environment do
    all_db_configs = Rails.configuration.database_configuration.select{ |dbs| dbs.include?(Rails.env + '_') }
    all_db_configs.each do |db_block, db_config|
      database = db_block.split(Rails.env + '_')[1]
      ActiveRecord::Base.establish_connection "#{Rails.env}_#{database}".to_sym
      email_to = PosSetting.last&.email_to&.split(',')
      email_cc = PosSetting.last&.email_cc&.split(',')
      email_bcc = PosSetting.last&.email_bcc&.split(',')
      date_for_folder = Date.yesterday.to_s.gsub('-', '')
      path_to_files = Dir[Rails.root.join("../../shared/version_reports/weekly/#{date_for_folder}/#{database}/*").to_s]
      ReportMailer.send_report_files_email(email_to, email_cc, email_bcc, path_to_files, database, 'Weekly', 'Log').deliver
      # remove_dir(Rails.root.join("../../shared/version_reports/weekly/#{date_for_folder}/#{database}"))
    end
  end

  desc "Load report_files_save"
  task report_files_save_monthly: :environment do
    all_db_configs = Rails.configuration.database_configuration.select{ |dbs| dbs.include?(Rails.env + '_') }
    all_db_configs.each do |db_block, db_config|
      database = db_block.split(Rails.env + '_')[1]
      ActiveRecord::Base.establish_connection "#{Rails.env}_#{database}".to_sym
      reports = %w[chart-of-account sysuser-ledger-book staff-ledger-book sale purchase payment expense investment payable recieveable]
      reports.each do |a|
        ScheduledReportPdfJob.perform_later(database, a, 'monthly', nil)
      end
    end
  end

  desc "Load report_files_save"
  task logs_files_save_monthly: :environment do
    all_db_configs = Rails.configuration.database_configuration.select{ |dbs| dbs.include?(Rails.env + '_') }
    all_db_configs.each do |db_block, db_config|
      database = db_block.split(Rails.env + '_')[1]
      ActiveRecord::Base.establish_connection "#{Rails.env}_#{database}".to_sym
      reports = %w[sysuser-ledger-book staff-ledger-book sale purchase payment expense investment]
      reports.each do |a|
        ScheduledReportPdfJob.perform_later(database, a, 'monthly', 'logs')
      end
    end
  end

  desc 'Load send_report_files'
  task send_report_files_monthly: :environment do
    all_db_configs = Rails.configuration.database_configuration.select{ |dbs| dbs.include?(Rails.env + '_') }
    all_db_configs.each do |db_block, db_config|
      database = db_block.split(Rails.env + '_')[1]
      ActiveRecord::Base.establish_connection "#{Rails.env}_#{database}".to_sym
      email_to = PosSetting.last&.email_to&.split(',')
      email_cc = PosSetting.last&.email_cc&.split(',')
      email_bcc = PosSetting.last&.email_bcc&.split(',')
      date_for_folder = Date.yesterday.to_s.gsub('-', '')
      path_to_files = Dir[Rails.root.join("../../shared/reports/monthly/#{date_for_folder}/#{database}/*").to_s]
      ReportMailer.send_report_files_email(email_to, email_cc, email_bcc, path_to_files, database, 'Monthly', 'Report').deliver
      # remove_dir(Rails.root.join("../../shared/reports/monthly/#{date_for_folder}/#{database}"))
    end
  end

  desc 'Load send_report_files'
  task send_logs_files_monthly: :environment do
    all_db_configs = Rails.configuration.database_configuration.select{ |dbs| dbs.include?(Rails.env + '_') }
    all_db_configs.each do |db_block, db_config|
      database = db_block.split(Rails.env + '_')[1]
      ActiveRecord::Base.establish_connection "#{Rails.env}_#{database}".to_sym
      email_to = PosSetting.last&.email_to&.split(',')
      email_cc = PosSetting.last&.email_cc&.split(',')
      email_bcc = PosSetting.last&.email_bcc&.split(',')
      date_for_folder = Date.yesterday.to_s.gsub('-', '')
      path_to_files = Dir[Rails.root.join("../../shared/version_reports/monthly/#{date_for_folder}/#{database}/*").to_s]
      ReportMailer.send_report_files_email(email_to, email_cc, email_bcc, path_to_files, database, 'Monthly', 'Log').deliver
      # remove_dir(Rails.root.join("../../shared/version_reports/monthly/#{date_for_folder}/#{database}"))

    end
  end

  desc 'Load follow_ups_notify'
  task follow_ups_notify: :environment do
    all_db_configs = Rails.configuration.database_configuration.select{ |dbs| dbs.include?(Rails.env + '_') }
    all_db_configs.each do |db_block, db_config|
      database = db_block.split(Rails.env + '_')[1]
      ActiveRecord::Base.establish_connection "#{Rails.env}_#{database}".to_sym
      email_to = PosSetting.last&.email_to&.split(',')
      email_cc = PosSetting.last&.email_cc&.split(',')
      email_bcc = PosSetting.last&.email_bcc&.split(',')
      follow_ups = FollowUp.where(date: Time.current.all_day)
      ReportMailer.follow_ups_notification(email_to, email_cc, email_bcc, follow_ups).deliver
    end
  end

  desc 'Load balance_adjustment'
  task balance_adjustment: :environment do
    all_db_configs = Rails.configuration.database_configuration.select{ |dbs| dbs.include?(Rails.env + '_') }
    all_db_configs.each do |db_block, db_config|
      database = db_block.split(Rails.env + '_')[1]
      ActiveRecord::Base.establish_connection "#{Rails.env}_#{database}".to_sym
      SysUser.all.each do |u|
        UserLedgerAdjustmentJob.perform_now(database, u.id)
      end
      Staff.all.each do |s|
        StaffLedgerAdjustmentJob.perform_now(database, s.id)
      end
      Account.all.each do |a|
        PaymentsAdjustmentJob.perform_now(database, a.id)
      end
    end
  end
end
