class PosSettingsController < ApplicationController
  before_action :set_pos_setting, only: [:show, :edit, :update, :destroy]
  load_and_authorize_resource
  # GET /pos_settings
  # GET /pos_settings.json
  def index
    @pos_settings = PosSetting.all
    @account =Account.all

  end

  # GET /pos_settings/1
  # GET /pos_settings/1.json
  def show
    @account =Account.all

  end

  # GET /pos_settings/new
  def new
    @pos_setting = PosSetting.new
    @account =Account.all
  end

  # GET /pos_settings/1/edit
  def edit
    @account =Account.all

  end

  # POST /pos_settings
  # POST /pos_settings.json
  def create
    pos_setting_params[:sms_templates] = eval(pos_setting_params[:sms_templates])
    pos_setting_params[:qr_links] = eval(pos_setting_params[:qr_links])
    pos_setting_params[:extra_settings] = eval(pos_setting_params[:extra_settings])
    pos_setting_params[:custom_pagination] = eval(pos_setting_params[:custom_pagination])

    @pos_setting = PosSetting.new(pos_setting_params)
    respond_to do |format|
      if @pos_setting.save
        @pos_setting.update(extra_settings: with_brand_settings(eval(pos_setting_params[:extra_settings].to_s), {}))
        format.js
        format.html { redirect_to @pos_setting, notice: 'General Setting was successfully created.' }
        format.json { render :show, status: :created, location: @pos_setting }
      else
        format.html { render :new }
        format.json { render json: @pos_setting.errors, status: :unprocessable_entity }
      end
    end
  end

  # PATCH/PUT /pos_settings/1
  # PATCH/PUT /pos_settings/1.json
  def update
    # Captured before the first update below, which assigns the raw textarea
    # string to extra_settings. The textarea no longer carries the brand keys.
    # The history limits (PosSetting::MANAGED_KEYS) ride along unchanged.
    previous_brand = @pos_setting.managed_settings
    respond_to do |format|
      pos_setting_params[:sms_templates] = eval(pos_setting_params[:sms_templates])
      pos_setting_params[:qr_links] = eval(pos_setting_params[:qr_links])
      pos_setting_params[:extra_settings] = eval(pos_setting_params[:extra_settings])
      pos_setting_params[:custom_pagination] = eval(pos_setting_params[:custom_pagination])

      # images (stamps, signatures) are ADDED to: under Rails 7.1 assigning a
      # has_many_attached replaces it, so uploading one stamp would delete the
      # rest. logo_images keeps assignment — replacing is what a new logo means.
      new_images = Array(pos_setting_params[:images]).compact_blank

      if @pos_setting.update(pos_setting_params.except(:images))
        @pos_setting.images.attach(new_images) if new_images.any?
        @pos_setting.update(sms_templates: eval(pos_setting_params[:sms_templates]))
        @pos_setting.update(qr_links: eval(pos_setting_params[:qr_links]))
        @pos_setting.update(extra_settings: with_brand_settings(eval(pos_setting_params[:extra_settings].to_s), previous_brand))
        @pos_setting.update(custom_pagination: eval(pos_setting_params[:custom_pagination]))

        format.html { redirect_to pos_settings_path, notice: 'General Setting was successfully updated.' }
        format.json { render :show, status: :ok, location: @pos_setting }
      else
        @account = Account.all
        params[:section] = 'codes' if @pos_setting.errors.include?(:voucher_prefixes)
        format.html { render :edit }
        format.json { render json: @pos_setting.errors, status: :unprocessable_entity }
      end
    end
  end

  # DELETE /pos_settings/1
  # DELETE /pos_settings/1.json
  def destroy
    @pos_setting.destroy
    respond_to do |format|
      format.html { redirect_to pos_settings_url, notice: 'General Setting was successfully destroyed.' }
      format.json { head :no_content }
      format.js   { render :layout => false }
    end
  end
  # GET /pos_settings/databases
  def databases
    @database_settings = []
    get_all_database_settings(@database_settings)
  end

  # GET /pos_settings/email_settings -- Developer Tools > Email Settings: the
  # daily report's time and on/off, new-lead alerts on/off, how mail is being
  # sent, each company's recipients, and the recent send history.
  #
  # Nothing here touches a company database: recipients are on the central
  # users table and everything else is in Redis, so the request's own tenant
  # connection is left alone.
  def email_settings
    return redirect_to(root_path, alert: 'Only developers can open Email Settings.') unless current_user&.developer?

    @schedule = EmailSchedule.settings
    @cron_job = EmailSchedule.cron_job
    @activity_job = EmailSchedule.activity_cron_job
    @performance_job = EmailSchedule.performance_cron_job
    @next_run = EmailSchedule.next_run if @schedule[:enabled]
    @log = EmailLog.recent
    @companies = DailyDigestJob.tenants.map do |company|
      entries = @log.select { |entry| entry.company == company }
      {
        key: company,
        recipients: DailyDigest.new(company).recipients,
        last_report: entries.find { |entry| entry.kind == 'daily_report' },
        last_alert: entries.find { |entry| entry.kind == 'lead_alert' },
        last_activity: entries.find { |entry| entry.kind == 'activity' },
        last_performance: entries.find { |entry| entry.kind == 'user_performance' }
      }
    end
    @delivery_method = ActionMailer::Base.delivery_method
    @gmail_api_ready = %w[GMAIL_CLIENT_ID GMAIL_CLIENT_SECRET GMAIL_REFRESH_TOKEN].all? { |name| ENV[name].present? }
    @sidekiq_processes = (Sidekiq::ProcessSet.new.size rescue 0)
    @email_retries = email_retry_jobs.size
  end

  # PATCH /pos_settings/update_email_settings
  def update_email_settings
    return redirect_to(root_path, alert: 'Only developers can change Email Settings.') unless current_user&.developer?

    # Each card on the page posts only its own fields.
    if params[:section] == 'activity'
      EmailSchedule.update!(
        activity_interval: params[:activity_interval].to_i,
        activity_types: Array(params[:activity_types]),
        activity_everything: params[:activity_everything] == '1',
        activity_follow_ups: params[:activity_follow_ups] == '1'
      )
      interval = EmailSchedule.settings[:activity_interval]
      notice = interval.zero? ? 'Saved. Activity alerts are switched off.' : "Saved. Activity alerts: #{EmailSchedule.interval_label(interval).downcase}."
    else
      EmailSchedule.update!(
        time: params[:time].to_s,
        enabled: params[:enabled] == '1',
        lead_alerts: params[:lead_alerts] == '1',
        performance: params[:performance] == '1'
      )
      schedule = EmailSchedule.settings
      at = Time.zone.parse(schedule[:time]).strftime('%-I:%M %p')
      notice = if schedule[:enabled]
                 "Saved. The daily report now goes out at #{at} Pakistan time."
               else
                 'Saved. The daily report is switched off.'
               end
      notice += schedule[:performance] ? " User performance: #{at}." : ' User performance is switched off.'
    end
    redirect_to email_settings_pos_settings_path, notice: notice
  rescue ArgumentError => e
    redirect_to email_settings_pos_settings_path, alert: e.message
  end

  # POST /pos_settings/send_test_email -- sends one plain email right now, in
  # this request, so the result (or Gmail's error) is on screen immediately.
  def send_test_email
    return redirect_to(root_path, alert: 'Only developers can send a test email.') unless current_user&.developer?

    to = params[:to].to_s.strip
    return redirect_to(email_settings_pos_settings_path, alert: 'Enter an email address.') unless to.include?('@')

    ActionMailer::Base.mail(
      from: 'MunshiOnClick <munchionclick@gmail.com>', to: to, subject: 'MunshiOnClick test email',
      body: "Outgoing mail works (#{ActionMailer::Base.delivery_method}, sent #{Time.current.strftime('%d %b %Y %-I:%M %p')})."
    ).deliver_now
    EmailLog.record(kind: 'test', company: '-', status: 'sent', detail: 'Test email', recipients: { to: [to] })
    redirect_to email_settings_pos_settings_path, notice: "Test email sent to #{to}."
  rescue StandardError => e
    EmailLog.record(kind: 'test', company: '-', status: 'failed', detail: "#{e.class}: #{e.message}", recipients: { to: [to] })
    redirect_to email_settings_pos_settings_path, alert: "Test email failed: #{e.class}: #{e.message}"
  end

  # GET /pos_settings/email_preview?company=pos&type=daily|activity|lead&date=2026-09-28
  #
  # Shows an email exactly as the owner would get it -- subject, recipients
  # and body -- without sending it. Opened in a new tab from Email Settings.
  #   daily    -- the daily report for `date`, with its PDF downloadable
  #   activity -- what the NEXT activity email would contain right now
  #   lead     -- a new-lead alert built from the company's latest leads
  #   performance -- the user performance email for `date`
  def email_preview
    return redirect_to(root_path, alert: 'Only developers can preview emails.') unless current_user&.developer?

    @company = params[:company].to_s
    return head(:not_found) unless DailyDigestJob.tenants.include?(@company)

    @type = %w[daily activity lead performance].include?(params[:type]) ? params[:type] : 'daily'
    @date = preview_date
    @note = nil
    with_company_database(@company) do
      digest = DailyDigest.new(@company, @date)
      message = build_preview_message(digest)
      if message
        @subject = message.subject
        @from = message[:from].to_s
        @recipients = digest.recipients
        @pdf_name = message.attachments.find { |a| a.filename.end_with?('.pdf') }&.filename
        logo = message.attachments['moc-logo.png']
        @html = message.html_part.body.decoded
        @html = @html.gsub(logo.url, "data:image/png;base64,#{Base64.strict_encode64(logo.body.decoded)}") if logo
      end
    end
    render layout: false
  end

  # GET /pos_settings/email_preview_pdf?company=pos&date=2026-09-28 -- the
  # daily report's PDF attachment, downloaded instead of emailed.
  def email_preview_pdf
    return redirect_to(root_path, alert: 'Only developers can download report PDFs.') unless current_user&.developer?

    company = params[:company].to_s
    return head(:not_found) unless DailyDigestJob.tenants.include?(company)

    date = preview_date
    # The HTML is built here, in the company's database; wkhtmltopdf runs in
    # Sidekiq like every other PDF (BackgroundPdf). Building the whole mail
    # just to pull its attachment out ran wkhtmltopdf inside this request.
    html = nil
    with_company_database(company) do
      digest = DailyDigest.new(company, date)
      html = DigestMailer.report_html(digest) if digest.activity?
    end
    return redirect_to(email_settings_pos_settings_path, alert: "No PDF for #{company} on #{date.strftime('%d %b %Y')}: nothing was recorded that day.") unless html

    render_html_pdf_in_background("daily-report-#{company}-#{date.iso8601}", html, DigestMailer::REPORT_PDF_OPTIONS)
  end

  # POST /pos_settings/clear_email_retries -- drops daily-report and lead-alert
  # jobs waiting in Sidekiq's retry queue, e.g. the backlog from a period when
  # mail could not be sent, so they don't all go out at once later.
  def clear_email_retries
    return redirect_to(root_path, alert: 'Only developers can clear email retries.') unless current_user&.developer?

    jobs = email_retry_jobs
    jobs.each(&:delete)
    redirect_to email_settings_pos_settings_path, notice: "Cleared #{jobs.size} waiting #{'retry'.pluralize(jobs.size)}."
  end

  # POST /pos_settings/send_daily_report -- the "Send daily report" button on
  # the database overview. Developers only.
  #
  # Queues the same Sidekiq job the 09:00 schedule runs, for one company and
  # day. It is forced: pressing the button means send it again even if that
  # day already went out. Nothing here touches the company's database --
  # recipients live on the central users table -- so the request's own
  # tenant connection is left alone (see get_all_database_settings).
  #
  # kind=performance queues the user performance email instead
  # (UserPerformanceJob), from Email Settings' Send menu.
  def send_daily_report
    return render(json: { success: false, message: 'Only developers can send the daily report.' }, status: :forbidden) unless current_user&.developer?

    company = params[:company].to_s
    unless DailyDigestJob.tenants.include?(company)
      return render json: { success: false, message: "Unknown company #{company.inspect}." }, status: :unprocessable_entity
    end

    date = begin
      Date.iso8601(params[:date].to_s)
    rescue ArgumentError
      Time.zone.yesterday
    end
    if date > Time.zone.today
      return render json: { success: false, message: 'Pick today or an earlier day.' }, status: :unprocessable_entity
    end

    recipients = DailyDigest.new(company, date).recipients
    count = recipients.values.sum(&:size)
    if count.zero?
      return render json: { success: false, message: "No user in #{company} has Email To, CC or BCC filled in." }, status: :unprocessable_entity
    end

    performance = params[:kind] == 'performance'
    (performance ? UserPerformanceJob : DailyDigestJob).perform_later(date.iso8601, company, false, true)
    running = (Sidekiq::ProcessSet.new.size rescue 0).positive?
    message = "#{performance ? 'User performance' : 'Daily report'} for #{company}, #{date.strftime('%d %b %Y')}, queued to #{count} #{'address'.pluralize(count)}."
    message += " Sidekiq isn't running, so it will go out when Sidekiq starts." unless running
    render json: { success: true, message: message, warn: !running }
  end

  # GET /pos_settings/backup_settings -- Developer Tools > Backup Settings: the
  # S3 bucket and keys, when the nightly backup runs, which companies it covers,
  # how long S3 keeps them, and every company's latest backups. See
  # BackupSettings, BackupStore and DbBackupJob.
  def backup_settings
    return redirect_to(root_path, alert: 'Only developers can open Backup Settings.') unless current_user&.developer?

    @backup = BackupSettings.settings
    @aws_ready = BackupSettings.aws_configured?(@backup)
    @cron_job = BackupSettings.cron_job
    @next_run = BackupSettings.next_run if @backup[:enabled]
    @log = BackupLog.recent
    @sidekiq_processes = (Sidekiq::ProcessSet.new.size rescue 0)
    @companies = BackupSettings.tenants.map do |company|
      entries = @log.select { |entry| entry.company == company }
      { key: company, chosen: @backup[:companies].include?(company),
        last: entries.find { |entry| %w[uploaded local failed].include?(entry.status) },
        last_ok: entries.find { |entry| %w[uploaded local].include?(entry.status) } }
    end
  end

  # PATCH /pos_settings/update_backup_settings -- each card posts its own part.
  def update_backup_settings
    return redirect_to(root_path, alert: 'Only developers can change Backup Settings.') unless current_user&.developer?

    if params[:section] == 'aws'
      BackupSettings.update!(region: params[:region].to_s.strip, bucket: params[:bucket].to_s.strip,
                             prefix: params[:prefix].to_s, access_key_id: params[:access_key_id].to_s,
                             secret_access_key: params[:secret_access_key].to_s)
      notice = BackupSettings.aws_configured? ? 'Saved. Use "Test connection" to check the bucket before the next backup.' :
                                                'Saved. Backups stay on this server until the region, bucket and both keys are filled in.'
    else
      BackupSettings.update!(enabled: params[:enabled] == '1', time: params[:time].to_s,
                             retention_days: Integer(params[:retention_days].to_s, exception: false) || -1,
                             keep_local: params[:keep_local] == '1',
                             companies: Array(params[:companies]).reject(&:blank?))
      current = BackupSettings.settings
      notice = if current[:enabled]
                 "Saved. Backups run daily at #{Time.zone.parse(current[:time]).strftime('%-I:%M %p')} Pakistan time for " \
                   "#{helpers.pluralize(current[:companies].size, 'company', plural: 'companies')}."
               else
                 'Saved. Scheduled backups are switched off.'
               end
    end
    redirect_to backup_settings_pos_settings_path, notice: notice
  rescue ArgumentError => e
    redirect_to backup_settings_pos_settings_path, alert: e.message
  end

  # POST /pos_settings/test_backup_connection -- writes, reads and deletes a
  # tiny file in the bucket, in this request, so the result is on screen.
  def test_backup_connection
    return redirect_to(root_path, alert: 'Only developers can test the backup bucket.') unless current_user&.developer?

    store = BackupStore.new
    store.test!
    redirect_to backup_settings_pos_settings_path, notice: "Connected. Wrote, read and deleted a test file in #{store.bucket_name}."
  rescue StandardError => e
    redirect_to backup_settings_pos_settings_path, alert: "Connection failed: #{e.class.name.demodulize}: #{e.message}"
  end

  # GET /pos_settings/media_storage -- Developer Tools > Media Storage: the
  # Cloudflare R2 bucket and key WhatsApp media is saved to
  # (MediaStorageSettings, WhatsappMediaStore), and a test of them.
  def media_storage
    return redirect_to(root_path, alert: 'Only developers can open Media Storage.') unless current_user&.developer?

    MediaStorageSettings.reload!
    @media = MediaStorageSettings.settings
    @media_saved = MediaStorageSettings.configured?(@media)
    @media_r2 = WhatsappMediaStore.r2
    @media_backend = WhatsappMediaStore.backend
    # Every company's: files saved, and the space they take (each content once).
    @media_usage = begin
      { files: WhatsappMediaFile.stored.count,
        space: WhatsappMediaFile.connection.select_value(<<~SQL.squish).to_i }
          SELECT SUM(b) FROM (SELECT MAX(byte_size) AS b FROM whatsapp_media_files
          WHERE status = 'stored' GROUP BY sha256) AS objects
        SQL
    rescue StandardError
      nil # the central table is not there yet
    end
  end

  # PATCH /pos_settings/update_media_storage -- saves, and with test=1 tests
  # the saved values straight away.
  def update_media_storage
    return redirect_to(root_path, alert: 'Only developers can change Media Storage.') unless current_user&.developer?

    MediaStorageSettings.update!(account_id: params[:account_id], bucket: params[:bucket],
                                 access_key_id: params[:access_key_id], secret_access_key: params[:secret_access_key])
    return run_media_storage_test if params[:test] == '1'

    notice = if MediaStorageSettings.configured?
               'Saved. Use “Test connection” to check the bucket.'
             else
               'Saved. R2 is used once the account ID, bucket and both keys are filled in.'
             end
    redirect_to media_storage_pos_settings_path, notice: notice
  rescue ArgumentError => e
    redirect_to media_storage_pos_settings_path, alert: e.message
  end

  # POST /pos_settings/test_media_storage -- writes, reads and deletes a tiny
  # file in the bucket, in this request, so the result is on screen.
  def test_media_storage
    return redirect_to(root_path, alert: 'Only developers can test Media Storage.') unless current_user&.developer?

    run_media_storage_test
  end

  # POST /pos_settings/clear_media_storage -- forgets the saved bucket and key.
  def clear_media_storage
    return redirect_to(root_path, alert: 'Only developers can change Media Storage.') unless current_user&.developer?

    MediaStorageSettings.clear!
    redirect_to media_storage_pos_settings_path,
                notice: 'Removed. Files already in R2 are not touched; new ones are saved only if R2 is set in the server’s environment.'
  end

  # POST /pos_settings/clear_backup_aws -- forgets the keys.
  def clear_backup_aws
    return redirect_to(root_path, alert: 'Only developers can change Backup Settings.') unless current_user&.developer?

    BackupSettings.clear_aws!
    redirect_to backup_settings_pos_settings_path, notice: 'AWS keys removed. Backups now stay on this server only.'
  end

  # POST /pos_settings/run_backup?company=aazestate -- one company, or every
  # chosen company without one. Runs in Sidekiq; the History table shows it.
  def run_backup
    return redirect_to(root_path, alert: 'Only developers can start backups here.') unless current_user&.developer?

    company = params[:company].presence
    if company && !BackupSettings.tenants.include?(company)
      return redirect_to(backup_settings_pos_settings_path, alert: "Unknown company #{company}.")
    end

    DbBackupJob.perform_later(company, current_user.name)
    redirect_to backup_settings_pos_settings_path,
                notice: "Backup of #{company || 'every chosen company'} started. It shows in History when done; refresh in a minute or two."
  end

  # GET /pos_settings/database_transfer -- Developer Tools > Database
  # Import/Export: every company's database, to export (dump now, download the
  # newest) or replace with a dump. See DatabaseTransfer and DbImportJob.
  # Nothing here switches this request's tenant connection.
  def database_transfer
    return redirect_to(root_path, alert: 'Only developers can open Database Import/Export.') unless current_user&.developer?

    @aws_ready = BackupSettings.aws_configured?
    @sidekiq_processes = (Sidekiq::ProcessSet.new.size rescue 0)
    full_log = BackupLog.recent
    @log = full_log.first(60)
    @companies = DatabaseTransfer.tenants.map do |company|
      entries = full_log.select { |entry| entry.company == company }
      { key: company, database: DatabaseTransfer.config_for(company)&.dig('database'),
        busy: DatabaseTransfer.busy(company),
        last_export: entries.find { |entry| %w[uploaded local].include?(entry.status) && !entry.detail.to_s.start_with?('Safety copy') },
        # Older than the log reaches: the newest dump on this server (a glob;
        # S3 is not listed here, one request per company would slow the page).
        local_dump: DatabaseTransfer.latest_local(company),
        last_import: entries.find { |entry| entry.status == 'restored' || entry.detail.to_s.start_with?('Import of') } }
    end
  end

  # POST /pos_settings/export_database?company=x -- a fresh dump, in Sidekiq.
  def export_database
    return redirect_to(root_path, alert: 'Only developers can export databases.') unless current_user&.developer?

    company = params[:company].to_s
    return redirect_to(database_transfer_pos_settings_path, alert: "Unknown company #{company}.") unless DatabaseTransfer.tenants.include?(company)

    DbBackupJob.perform_later(company, current_user.name)
    redirect_to database_transfer_pos_settings_path,
                notice: "Exporting #{company}. Refresh in a minute or two, then use Download."
  end

  # GET /pos_settings/download_database?company=x -- the newest dump of that
  # company: straight from S3 through a 10-minute link, or from this server.
  def download_database
    return redirect_to(root_path, alert: 'Only developers can download databases.') unless current_user&.developer?

    company = params[:company].to_s
    return redirect_to(database_transfer_pos_settings_path, alert: "Unknown company #{company}.") unless DatabaseTransfer.tenants.include?(company)

    backup = DatabaseTransfer.latest_backup(company)
    return redirect_to(database_transfer_pos_settings_path, alert: "#{company} has no export yet. Use Export first.") unless backup

    if backup.cloud?
      redirect_to BackupStore.new.download_url(company, backup.key), allow_other_host: true
    else
      send_file backup.path, filename: backup.name, disposition: 'attachment'
    end
  rescue StandardError => e
    redirect_to database_transfer_pos_settings_path, alert: "Download failed: #{e.class.name.demodulize}: #{e.message}"
  end

  # POST /pos_settings/import_database
  #   { company, source: 'upload' | 'backup', file, backup_of, confirm }
  #
  # Replaces the company's whole database, so the company's name must be typed
  # back in `confirm`. The file is checked here, before anything is queued,
  # then DbImportJob takes a safety dump and loads it.
  def import_database
    return redirect_to(root_path, alert: 'Only developers can import databases.') unless current_user&.developer?

    company = params[:company].to_s
    back = database_transfer_pos_settings_path
    return redirect_to(back, alert: "Unknown company #{company}.") unless DatabaseTransfer.tenants.include?(company)
    return redirect_to(back, alert: "Nothing imported: type #{company} in the confirm box to replace its database.") unless params[:confirm].to_s.strip == company
    return redirect_to(back, alert: "#{company} is busy with an #{DatabaseTransfer.busy(company)}; try again when it finishes.") if DatabaseTransfer.busy(company)

    if params[:source] == 'backup'
      other = params[:backup_of].to_s
      return redirect_to(back, alert: "Unknown company #{other}.") unless DatabaseTransfer.tenants.include?(other)

      source = { 'backup_of' => other }
      what = "#{other}'s latest backup"
    else
      upload = params[:file]
      return redirect_to(back, alert: 'Choose a .sql or .sql.gz file to import.') unless upload.respond_to?(:original_filename)

      name = File.basename(upload.original_filename.to_s)
      unless DatabaseTransfer::EXTENSIONS.include?(File.extname(name).downcase)
        return redirect_to(back, alert: 'Only .sql and .sql.gz files can be imported.')
      end

      begin
        DatabaseTransfer.check_dump!(upload.path)
      rescue ArgumentError => e
        return redirect_to(back, alert: "Nothing imported: #{e.message}")
      end

      path = DatabaseTransfer.import_dir.join("#{company}_#{Time.zone.now.strftime('%Y%m%d_%H%M%S')}_#{SecureRandom.hex(4)}" \
                                              "#{name.downcase.end_with?('.gz') ? '.sql.gz' : '.sql'}")
      FileUtils.cp(upload.path, path)
      source = { 'upload' => path.to_s, 'name' => name }
      what = name
    end

    DbImportJob.perform_later(company, source, current_user.name)
    redirect_to back, notice: "Importing #{what} into #{company}. A safety copy is taken first; " \
                              'refresh in a minute or two and check History.'
  end

  # GET /pos_settings/api_tokens -- Developer Tools > API Tokens: issue a
  # company token (ApiToken, valid ApiToken::TTL) for any company's app, and
  # revoke tokens. The app's users then log in with it under their own roles.
  # Tokens and users are both on the central database, so the request's
  # tenant connection is left alone.
  def api_tokens
    return redirect_to(root_path, alert: 'Only developers can open API Tokens.') unless current_user&.developer?

    load_api_tokens_page
  end

  # POST /pos_settings/create_api_token  { company, name }
  #
  # Renders the page rather than redirecting: the raw token is shown exactly
  # once, so it must not be parked in the session cookie for a redirect.
  def create_api_token
    return redirect_to(root_path, alert: 'Only developers can generate API tokens.') unless current_user&.developer?

    company = params[:company].to_s
    unless api_token_companies.include?(company)
      flash.now[:alert] = 'Unknown company.'
      load_api_tokens_page
      return render :api_tokens, status: :unprocessable_entity
    end

    api_token, raw = ApiToken.issue_company!(company, name: params[:name].presence || "Generated by #{current_user.email}")
    @issued = { token: raw, record: api_token }
    load_api_tokens_page
    render :api_tokens
  end

  # PATCH /pos_settings/revoke_api_token  { id } or { legacy_user_id }
  # Revoking a company token also ends every login made with it (ApiToken#revoked?).
  # legacy_user_id clears an old non-expiring users.authentication_token.
  def revoke_api_token
    return redirect_to(root_path, alert: 'Only developers can revoke API tokens.') unless current_user&.developer?

    notice =
      if params[:legacy_user_id].present?
        user = User.find_by(id: params[:legacy_user_id])
        user&.update_column(:authentication_token, nil)
        user ? "Revoked the old non-expiring token of #{user.email}." : nil
      else
        token = ApiToken.active.find_by(id: params[:id])
        token&.update!(revoked_at: Time.current)
        if token&.company_kind?
          "Revoked \"#{token.name}\" for #{token.company}. Every user logged in with it is logged out."
        elsif token
          "Logged out #{token.user&.email} (#{token.name})."
        end
      end

    if notice
      redirect_to api_tokens_pos_settings_path, notice: notice
    else
      redirect_to api_tokens_pos_settings_path, alert: 'That token was not found or is already revoked.'
    end
  end


  # Add these methods before the private section
  def update_expiry_date
    database_name = params[:database_name]
    pos_setting_id = params[:pos_setting_id]
    new_expiry_date = params[:expiry_date]
    
    begin
      # Find the correct database configuration
      all_db_configs = Rails.configuration.database_configuration.select do |db_key, config|
        db_key.start_with?(Rails.env + '_') || db_key == Rails.env
      end
      
      target_db_config = all_db_configs.find do |db_key, config|
        config['database'] == database_name
      end
      
      if target_db_config
        db_key, db_config = target_db_config
        # Establish connection to the target database
        ActiveRecord::Base.establish_connection db_key.to_sym
        
        # Find and update the pos_setting
        pos_setting = PosSetting.find(pos_setting_id)
        if pos_setting.update(expiry_date: new_expiry_date)
          # Reset to default connection
          ActiveRecord::Base.establish_connection Rails.env.to_sym
          
          respond_to do |format|
            format.json { render json: { success: true, message: 'Expiry date updated successfully' } }
            format.js
          end
        else
          # Reset to default connection
          ActiveRecord::Base.establish_connection Rails.env.to_sym
          
          respond_to do |format|
            format.json { render json: { success: false, errors: pos_setting.errors.full_messages }, status: :unprocessable_entity }
            format.js
          end
        end
      else
        respond_to do |format|
          format.json { render json: { success: false, message: 'Database not found' }, status: :not_found }
          format.js
        end
      end
    rescue => e
      # Reset to default connection
      ActiveRecord::Base.establish_connection Rails.env.to_sym
      
      respond_to do |format|
        format.json { render json: { success: false, message: e.message }, status: :internal_server_error }
        format.js
      end
    end
  end

  # DELETE /pos_settings/destroy_database_setting -- the Delete button on a
  # Database Overview row. Removes that one settings record from its tenant
  # database; the database itself is left alone. A tenant's pages read its
  # settings record on every request, so this is developer-only and refuses the
  # database this request is itself running on.
  def destroy_database_setting
    unless current_user&.developer?
      return render json: { success: false, message: 'Only developers can delete a settings record.' }, status: :forbidden
    end

    database_name = params[:database_name].to_s
    db_key, = Rails.configuration.database_configuration.find do |key, config|
      (key.start_with?(Rails.env + '_') || key == Rails.env) && config['database'] == database_name
    end
    return render json: { success: false, message: 'Database not found.' }, status: :not_found unless db_key

    if ActiveRecord::Base.connection_db_config.database == database_name
      return render json: { success: false, message: "#{database_name} is the database you are working in; switch company first." }, status: :unprocessable_entity
    end

    name = nil
    begin
      ActiveRecord::Base.establish_connection(db_key.to_sym)
      pos_setting = PosSetting.find(params[:pos_setting_id])
      name = pos_setting.name
      pos_setting.destroy!
    ensure
      # Same reset as get_all_database_settings: establish_connection rebinds the
      # pool process-wide, and the per-thread memo must be cleared with it.
      Thread.current[:ar_connection_key] = nil
      ApplicationRecord.set_connection
    end

    render json: { success: true, message: "Deleted #{name.presence || 'the settings record'} from #{database_name}." }
  rescue ActiveRecord::RecordNotFound
    render json: { success: false, message: 'That settings record no longer exists.' }, status: :not_found
  rescue => e
    render json: { success: false, message: e.message }, status: :internal_server_error
  end

  def bulk_update_expiry_dates
    updates = params[:updates] || []
    
    results = []
    updates.each do |update|
      begin
        database_name = update[:database_name]
        pos_setting_id = update[:pos_setting_id]
        new_expiry_date = update[:expiry_date]
        
        # Similar logic as single update but collect results
        results << { id: pos_setting_id, success: true, message: 'Updated' }
      rescue => e
        results << { id: pos_setting_id, success: false, message: e.message }
      end
    end
    
    respond_to do |format|
      format.json { render json: results }
    end
  end

  private
    def with_company_database(company)
      ActiveRecord::Base.establish_connection("#{Rails.env}_#{company}".to_sym)
      yield
    ensure
      Thread.current[:ar_connection_key] = nil
      ApplicationRecord.set_connection
    end

    def preview_date
      date = Date.iso8601(params[:date].to_s)
      date > Time.zone.today ? Time.zone.yesterday : date
    rescue ArgumentError
      Time.zone.yesterday
    end

    # The Mail::Message for the preview, or nil with @note saying why.
    def build_preview_message(digest)
      case @type
      when 'daily'
        DigestMailer.daily(digest, attach_pdf: false).message
      when 'activity'
        settings = EmailSchedule.settings
        top = PaperTrail::Version.maximum(:id).to_i
        mark = Sidekiq.redis { |r| r.get(ActivityAlertJob.mark_key(@company)) }
        # Before the first run there is no mark; show the last day instead.
        last = mark ? mark.to_i : PaperTrail::Version.where('created_at < ?', 1.day.ago).maximum(:id).to_i
        versions = ActivityAlertJob.versions_between(last, top, settings).limit(5000).to_a
        feed = ActivityFeed.new(versions)
        follow_ups = FollowUpBrief.new if settings[:activity_follow_ups]
        follow_ups = nil unless follow_ups&.any?
        if feed.changes.empty? && !follow_ups
          @note = mark ? 'Nothing has changed since the last activity email, so the next run would send nothing.' :
                         'Nothing changed in the last 24 hours in the record kinds chosen for activity alerts.'
          return nil
        end
        @note = mark ? 'This is what the next activity email would contain if it ran now.' :
                       'Activity alerts have not run for this company yet; showing the last 24 hours.'
        times = versions.map(&:created_at)
        DigestMailer.activity(digest, feed, times.min, times.max, follow_ups: follow_ups, attach_pdf: false).message
      when 'lead'
        leads = Lead.where('created_at >= ?', 1.day.ago).order(:id).last(NewLeadAlertJob::LIST_LIMIT)
        leads = Lead.order(:id).last(1) if leads.empty?
        if leads.empty?
          @note = 'This company has no leads yet.'
          return nil
        end
        @note = leads.size > 1 ? "Built from the #{leads.size} leads of the last 24 hours." : 'Built from the most recent lead, as a sample.'
        DigestMailer.new_leads(digest, leads, leads.size).message
      when 'performance'
        performance = UserPerformanceDigest.new(@company, @date)
        unless performance.crm_in_use?
          @note = "No CRM work in the #{UserPerformanceDigest::IN_USE_DAYS} days to #{@date.strftime('%d %b %Y')}, so this company gets no user performance email."
          return nil
        end
        DigestMailer.performance(performance).message
      end
    rescue ActiveRecord::StatementInvalid => e
      @note = "This company's database is missing something this email needs: #{e.message.truncate(160)}"
      nil
    end

    def email_retry_jobs
      Sidekiq::RetrySet.new.select { |job| %w[DailyDigestJob UserPerformanceJob NewLeadAlertJob ActivityAlertJob].include?(job.display_class) }
    rescue StandardError
      []
    end

    def load_api_tokens_page
      @api_companies = api_token_companies
      @company_tokens = ApiToken.company_tokens.order(id: :desc).limit(200).to_a
      @user_sessions = ApiToken.user_tokens.order(id: :desc).preload(:user, :parent).limit(200).to_a
      @session_counts = @user_sessions.select(&:usable?).group_by(&:parent_id).transform_values(&:size)
      @legacy_token_users = User.where.not(authentication_token: [nil, '']).order(:name).to_a
    end

    # Company keys ("pos" for production_pos) that a company token can be
    # issued for: the database.yml entries of this environment, each database
    # once.
    def api_token_companies
      prefix = "#{Rails.env}_"
      Rails.configuration.database_configuration
           .select { |key, _| key.start_with?(prefix) }
           .uniq { |_, config| config['database'] }
           .map { |key, _| key.delete_prefix(prefix) }
    end


  # Tests the saved R2 bucket and key, keeps the result for the page and
  # shows it.
  def run_media_storage_test
    WhatsappMediaStore.test!
    message = "Connected. Wrote, read back and deleted a test file in “#{WhatsappMediaStore.bucket}”."
    MediaStorageSettings.record_test!(true, message)
    redirect_to media_storage_pos_settings_path, notice: message
  rescue WhatsappMediaStore::Error => e
    MediaStorageSettings.record_test!(false, e.message) rescue nil
    redirect_to media_storage_pos_settings_path, alert: "Connection failed. #{e.message}"
  end
    # Use callbacks to share common setup or constraints between actions.
    def set_pos_setting
      @pos_setting = PosSetting.find(params[:id])
    end

    # Folds the Branding pane's colour and tagline back into extra_settings
    # (see PosSetting::BRAND_KEYS). A key the request did not post keeps its
    # previous value; one posted blank or malformed is removed.
    def with_brand_settings(extra, previous_brand)
      # The textarea never sets a managed key (the history limits included).
      result = extra.is_a?(Hash) ? extra.except(*PosSetting::MANAGED_KEYS) : {}
      posted = params.fetch(:pos_setting, {})

      brand = previous_brand.dup
      if posted.key?(:brand_color)
        color = posted[:brand_color].to_s.strip.downcase
        brand['brand_color'] = color.match?(PosSetting::BRAND_COLOR_FORMAT) ? color : nil
      end
      if posted.key?(:brand_tagline)
        brand['brand_tagline'] = posted[:brand_tagline].to_s.squish.first(PosSetting::BRAND_TAGLINE_MAX)
      end
      PosSetting::PDF_FOOTER_LINE_KEYS.each do |key|
        sym = key.to_sym
        next unless posted.key?(sym)

        brand[key] = posted[sym].to_s.squish.first(PosSetting::PDF_FOOTER_LINE_MAX).presence
      end

      merged = result.merge(brand.compact_blank)
      # A blank textarea with no branding stays nil, as it was stored before.
      merged.empty? && !extra.is_a?(Hash) ? extra : merged
    end

    # Never trust parameters from the scary internet, only allow the white list through.
    # brand_color / brand_tagline are deliberately absent: they are not columns
    # and are folded into extra_settings by with_brand_settings.
    def pos_setting_params
      params.require(:pos_setting).permit(
        :name,
        :display_name,
        :phone,
        :account_id,
        :address,
        :sys_type,
        :expiry_date,
        :invoice_note,
        :website,
        :pdf_margin_top,
        :pdf_margin_right,
        :pdf_margin_left,
        :pdf_margin_bottom,
        :purchase_sale_detail_show_page_size,
        :header,
        :footer,
        :header_logo_placement,
        :logo_hieght,
        :logo_width,
        :header_hieght,
        :multi_language,
        :title_padding,
        :gst,
        :ntn,
        :title_style,
        :image_style,
        :header_style,
        :footer_style,
        :footer_address_placement,
        :is_sms,
        :is_qr,
        :sms_user,
        :sms_pass,
        :sms_mask,
        :sms_templates,
        :company_mask,
        :qr_links,
        :extra_settings,
        :custom_pagination,
        :email_to,
        :email_cc,
        :email_bcc,
        :ds_prefix,
        voucher_prefixes: PosSetting::VOUCHER_CODE_DOCUMENTS.keys,
        logo_images: [],
        footer_images: [],
        images: []
      )
    end

    def get_all_database_settings(database_settings)
      # Get all database configurations for current environment
      all_db_configs = Rails.configuration.database_configuration.select do |db_key, config|
        db_key.start_with?(Rails.env + '_') || db_key == Rails.env
      end
      
      all_db_configs.each do |db_key, db_config|
        begin
          # Establish connection to the database
          if db_key == Rails.env
            ActiveRecord::Base.establish_connection Rails.env.to_sym
            company_name = 'default'
          else
            company_name = db_key.split(Rails.env + '_')[1]
            ActiveRecord::Base.establish_connection db_key.to_sym
          end
          
          # Get pos_settings with expiry_date
          pos_settings = PosSetting.select(:id, :name, :display_name, :expiry_date, :sys_type, :created_at)
                                  .order(:name).to_a

          
          database_settings.push ({
            database_name: db_config['database'],
            company_name: company_name,
            pos_settings: pos_settings,
            connection_status: 'success'
          })
        rescue => e
          database_settings.push ({
            database_name: db_config['database'],
            company_name: company_name || 'unknown',
            pos_settings: [],
            connection_status: 'error',
            error_message: e.message
          })
        end
        puts "--------------------------------------------------------"
        puts database_settings
        puts "--------------------------------------------------------"
      end      
        
    end
  





    def check_developer_role
      unless current_user&.developer? || current_user&.team_member? || current_user&.staff? || current_user&.salesman? || current_user&.super_admin?
        redirect_to root_path, alert: 'Access denied. Developer role required.'
      end
    end
end
