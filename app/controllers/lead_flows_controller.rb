# frozen_string_literal: true

# CRM → Lead Automations (/automations): Facebook Lead Ads straight into the
# CRM, built as a three-step flow (LeadFlow). Replaces Facebook → Zapier →
# Google Sheet → /api/crm_data_api.
#
#   index    the company's automations and connected Facebook accounts
#   create   a new draft, then the builder
#   show     the builder (Editor) and its history (Activity, ?tab=activity)
#   update   JSON save from the builder; picking a Page stores its token,
#            picking a form loads its questions
#   toggle   switch on (subscribes the Page's leadgen webhook) / pause
#   runs     JSON history for the Activity tab
#   retry_run, sync, test
#   facebook_connect / facebook_callback / facebook_disconnect   Facebook login
#   facebook_pages / facebook_forms                              JSON pickers
#
# Super admin and developer only: an automation decides where every ad lead
# of the company goes. Flows live on the central database keyed by the
# request's tenant (company_key), so one company never sees another's.
class LeadFlowsController < ApplicationController
  before_action :require_automation_admin
  before_action :load_flow, only: %i[show update destroy toggle runs retry_run sync test
                                      sheet_create sheet_pick sheet_test resend_sheet]
  before_action :require_meta_config, only: %i[facebook_connect facebook_callback]
  before_action :require_google_config, only: %i[google_connect google_callback]

  RUNS_PAGE = 50

  helper_method :flow_payload

  def index
    @flows = LeadFlow.for_company(company_key).order(created_at: :desc).preload(:facebook_account).to_a
    @accounts = FacebookAccount.for_company(company_key).order(:name).to_a
    @google_accounts = GoogleAccount.for_company(company_key).order(:email).to_a
    runs = LeadFlowRun.where(company: company_key)
    @stats = {
      active: @flows.count(&:active?),
      today: runs.where(status: %w[created updated], created_at: Time.current.beginning_of_day..).count,
      month: runs.where(status: 'created', created_at: 30.days.ago..).count,
      failed: runs.where(status: 'failed', created_at: 7.days.ago..).count
    }
    @sparks = @flows.to_h { |f| [f.id, f.daily_counts] }
    @meta_configured = MetaGraph.configured?
    @google_configured = GoogleApi.configured?
  end

  def create
    flow = LeadFlow.create!(
      company: company_key, name: 'Facebook leads → CRM', status: 'draft',
      created_by_id: current_user.id,
      facebook_account: FacebookAccount.for_company(company_key).order(updated_at: :desc).first,
      settings: LeadFlow::DEFAULT_SETTINGS.merge('lead_source_id' => default_facebook_source_id)
    )
    redirect_to lead_flow_path(flow)
  end

  def show
    @tab = params[:tab] == 'activity' ? 'activity' : 'editor'
    @accounts = FacebookAccount.for_company(company_key).order(:name).to_a
    @options = crm_options
    @meta_configured = MetaGraph.configured?
    @google_accounts = GoogleAccount.for_company(company_key).order(:email).to_a
  end

  # PATCH (JSON) { name, facebook_account_id, page_id, form_id, field_mapping, settings }
  def update
    attrs = params.permit(:name, :facebook_account_id, :page_id, :form_id).to_h
    @flow.name = attrs['name'].to_s.strip.first(120) if attrs['name'].present?

    if attrs.key?('facebook_account_id')
      account = FacebookAccount.for_company(company_key).find_by(id: attrs['facebook_account_id'])
      if account&.id != @flow.facebook_account_id
        @flow.facebook_account = account
        clear_trigger!
      end
    end

    if attrs.key?('page_id') && attrs['page_id'].to_s != @flow.page_id.to_s
      select_page!(attrs['page_id'].to_s.presence)
    end

    if attrs.key?('form_id') && (attrs['form_id'].to_s.presence != @flow.form_id || @flow.questions.empty?)
      select_form!(attrs['form_id'].to_s.presence)
    end

    if params[:field_mapping].respond_to?(:to_unsafe_h)
      allowed = LeadFlow::CRM_FIELD_KEYS + %w[ignore]
      @flow.field_mapping = params[:field_mapping].to_unsafe_h
                                                  .select { |k, v| k.to_s.match?(/\A[\w.-]{1,120}\z/) && allowed.include?(v.to_s) }
    end

    if params[:settings].respond_to?(:to_unsafe_h)
      s = params[:settings].to_unsafe_h.slice(*LeadFlow::DEFAULT_SETTINGS.keys)
      s['with_crm_contact'] = ActiveModel::Type::Boolean.new.cast(s['with_crm_contact']) if s.key?('with_crm_contact')
      s['assignment'] = 'pool' unless s['assignment'].nil? || %w[pool user none].include?(s['assignment'])
      s['extras'] = clean_extras(s['extras']) if s.key?('extras')
      s['node_positions'] = clean_positions(s['node_positions']) if s.key?('node_positions')
      clean_sheet_settings!(s)
      @flow.settings = @flow.settings.merge(s)
    end

    @flow.save!
    # A live flow moved to another Page must receive that Page's leads.
    subscribe_page! if @flow.active? && @flow.saved_change_to_page_id?
    render json: { flow: flow_payload(@flow) }
  rescue MetaGraph::Error => e
    render json: { error: e.message, reconnect: e.auth?, flow: flow_payload(@flow.reload) }, status: :unprocessable_entity
  end

  def destroy
    page_id = @flow.page_id
    token = @flow.page_access_token
    @flow.destroy
    unsubscribe_if_unused(page_id, token)
    redirect_to lead_flows_path, notice: 'Automation deleted.'
  end

  # PATCH { active: true|false }
  def toggle
    if ActiveModel::Type::Boolean.new.cast(params[:active])
      issues = @flow.setup_issues
      return render json: { error: issues.values.first, issues: issues }, status: :unprocessable_entity if issues.any?

      subscribe_page!
      @flow.update!(status: 'active', activated_at: Time.current)
    else
      @flow.update!(status: 'paused')
      unsubscribe_if_unused(@flow.page_id, @flow.page_access_token)
    end
    render json: { flow: flow_payload(@flow) }
  rescue MetaGraph::Error => e
    render json: { error: "Facebook refused the Page subscription: #{e.message}", reconnect: e.auth? }, status: :unprocessable_entity
  end

  # GET (JSON) ?status=failed&before=<id>
  def runs
    scope = @flow.runs.order(id: :desc)
    scope = scope.where(status: params[:status]) if LeadFlowRun::STATUSES.include?(params[:status])
    scope = scope.where('id < ?', params[:before].to_i) if params[:before].present?
    rows = scope.limit(RUNS_PAGE + 1).to_a
    counts = @flow.runs.group(:status).count
    render json: {
      runs: rows.first(RUNS_PAGE).map { |r| run_payload(r) },
      more: rows.size > RUNS_PAGE,
      counts: counts.merge('all' => counts.values.sum)
    }
  end

  def retry_run
    run = @flow.runs.find(params[:run_id])
    return render json: { error: 'That lead is already in the CRM.' }, status: :unprocessable_entity if run.done?

    run.update_columns(status: 'queued', error: nil, attempts: 0, updated_at: Time.current)
    FacebookLeadJob.perform_later(run.id)
    render json: { run: run_payload(run.reload) }
  end

  # POST { days: 1..90 }
  def sync
    return render json: { error: 'Choose a Facebook Page first.' }, status: :unprocessable_entity if @flow.page_access_token.blank?

    days = params[:days].to_i.clamp(1, 90)
    LeadFlowSyncJob.perform_later(@flow.id, days.days.ago.iso8601)
    render json: { message: "Syncing leads from the last #{days} #{'day'.pluralize(days)}. They appear here as they come in." }
  end

  # POST: the newest lead on the form, run through the mapping without saving,
  # so the builder can show what each node of the canvas would output:
  #   trigger     the Facebook lead (answers by question key + Meta's data)
  #   mapped      what the mapping hands the CRM (LeadIntake's input)
  #   lead        the CRM lead, with list ids turned into names
  #   sheet_row   [[column, value], ...] when the Google Sheet node is on
  def test
    token = @flow.page_access_token
    return render json: { error: 'Choose a Facebook Page first.' }, status: :unprocessable_entity if token.blank?

    graph = MetaGraph.new(token)
    form_ids = @flow.form_id.present? ? [@flow.form_id] : graph.forms(@flow.page_id).first(10).map { |f| f['id'] }
    sample = form_ids.lazy.map { |id| graph.form_leads(id, limit: 1).first }.find(&:present?)
    unless sample
      return render json: {
        error: 'This form has no leads yet. Send one with Meta’s Lead Ads Testing Tool, then try again.',
        testing_tool: 'https://developers.facebook.com/tools/lead-ads-testing'
      }, status: :unprocessable_entity
    end

    lead_json = graph.lead(sample['id'])
    data, answers = LeadFlowRunner.new(@flow).build_lead_data(lead_json)
    render json: {
      answers: answers, lead: preview_lead(data), mapped: data,
      trigger: test_trigger_item(lead_json, answers),
      sheet_row: @flow.settings['sheet_enabled'] ? test_sheet_row(lead_json, data, answers) : nil
    }
  rescue MetaGraph::Error => e
    render json: { error: e.message, reconnect: e.auth? }, status: :unprocessable_entity
  end

  # --- Google Sheet step ----------------------------------------------------

  # POST: a new spreadsheet in the step's Google account's Drive.
  def sheet_create
    account = sheet_account or return
    tab = sheet_tab_name(@flow.settings['sheet_tab'])
    attrs = LeadFlowSheet.create(account, title: "#{@flow.name} · Facebook leads", tab: tab)
    @flow.update!(settings: @flow.settings.merge(attrs))
    render json: { flow: flow_payload(@flow), message: "Created “#{attrs['spreadsheet_name']}” in #{account.label}’s Google Drive." }
  rescue GoogleApi::Error => e
    render json: { error: e.message, reconnect: e.auth? }, status: :unprocessable_entity
  end

  # POST { spreadsheet_id } from the Google Picker.
  def sheet_pick
    account = sheet_account or return
    id = params[:spreadsheet_id].to_s
    return render json: { error: 'No spreadsheet was chosen.' }, status: :unprocessable_entity unless id.match?(/\A[\w-]{20,100}\z/)

    attrs = LeadFlowSheet.adopt(account, id)
    tabs = attrs.delete('sheet_tabs')
    @flow.update!(settings: @flow.settings.merge(attrs))
    render json: { flow: flow_payload(@flow), tabs: tabs, message: "Leads will go to “#{attrs['spreadsheet_name']}”." }
  rescue GoogleApi::Error => e
    render json: { error: e.message, reconnect: e.auth? }, status: :unprocessable_entity
  end

  # POST: one sample row, written now, so the admin sees the sheet working.
  def sheet_test
    line = LeadFlowSheet.deliver(@flow, LeadFlowSheet.sample_row(@flow))
    render json: { message: "Test row written to “#{@flow.settings['spreadsheet_name']}”, row #{line}. Delete it whenever you like.",
                   url: @flow.settings['spreadsheet_url'] }
  rescue GoogleApi::Error => e
    render json: { error: e.message, reconnect: e.auth? }, status: :unprocessable_entity
  end

  def resend_sheet
    run = @flow.runs.find(params[:run_id])
    return render json: { error: 'Only leads that reached the CRM go to the sheet.' }, status: :unprocessable_entity unless run.done?
    return render json: { error: 'Switch the Google Sheet step on first.' }, status: :unprocessable_entity unless LeadFlowSheet.enabled?(@flow)

    LeadFlowSheetJob.perform_later(run.id)
    render json: { message: 'Sending to the Google Sheet. The status updates here in a moment.' }
  end

  # --- Google login ---------------------------------------------------------

  def google_connect
    state = SecureRandom.hex(16)
    session[:google_oauth] = { 'state' => state, 'flow_id' => params[:flow_id].presence, 'company' => company_key }
    redirect_to GoogleApi.oauth_url(redirect_uri: google_redirect_uri, state: state), allow_other_host: true
  end

  def google_callback
    saved = session.delete(:google_oauth) || {}
    back = saved['flow_id'].present? ? lead_flow_path(saved['flow_id']) : lead_flows_path

    return redirect_to back, alert: 'Google sign-in was cancelled.' if params[:error].present?
    unless saved['state'].present? && ActiveSupport::SecurityUtils.secure_compare(saved['state'], params[:state].to_s) &&
           saved['company'] == company_key
      return redirect_to back, alert: 'The Google sign-in expired. Please try again.'
    end

    token = GoogleApi.exchange_code(params[:code].to_s, redirect_uri: google_redirect_uri)
    user = token[:user]
    account = GoogleAccount.find_or_initialize_by(company: company_key, google_user_id: user['sub'].to_s)
    account.assign_attributes(email: user['email'], name: user['name'], picture_url: user['picture'],
                              connected_by_id: current_user.id,
                              access_token_ciphertext: MetaSecret.encrypt(token[:access_token]),
                              access_token_expires_at: token[:expires_at])
    # Google sends a refresh token only on consent; keep the old one otherwise.
    account.refresh_token = token[:refresh_token] if token[:refresh_token].present?
    account.save!

    if saved['flow_id'].present?
      flow = LeadFlow.for_company(company_key).find_by(id: saved['flow_id'])
      if flow && flow.settings['google_account_id'].to_s != account.id.to_s
        flow.update!(settings: flow.settings.merge('google_account_id' => account.id, 'sheet_enabled' => true)
                                     .merge(LeadFlow::SHEET_SPREADSHEET_KEYS.index_with(nil)))
      end
    end
    redirect_to back, notice: "Connected Google as #{account.label}."
  rescue GoogleApi::Error => e
    redirect_to back, alert: "Google sign-in failed: #{e.message}"
  end

  def google_disconnect
    account = GoogleAccount.for_company(company_key).find(params[:account_id])
    in_use = LeadFlow.for_company(company_key).active.count { |f| f.settings['sheet_enabled'] && f.settings['google_account_id'].to_s == account.id.to_s }
    if in_use.positive?
      return redirect_to lead_flows_path,
                         alert: "#{account.label} still fills the sheet of #{in_use} active #{'automation'.pluralize(in_use)}. Switch their sheet step off first."
    end

    account.destroy
    redirect_to lead_flows_path, notice: "Disconnected Google account #{account.label}."
  end

  # GET (JSON) ?account_id: a short-lived token for the Google Picker in the
  # admin's browser. drive.file only, and the Picker is what grants the CRM
  # the one file the user picks.
  def google_token
    return render json: { error: 'Choosing an existing sheet is not set up on this server.' }, status: :unprocessable_entity unless GoogleApi.picker_configured?

    account = GoogleAccount.for_company(company_key).find(params[:account_id])
    render json: { token: account.access_token!, api_key: ENV['GOOGLE_API_KEY'], app_id: ENV['GOOGLE_APP_ID'] }
  rescue GoogleApi::Error => e
    render json: { error: e.message, reconnect: e.auth? }, status: :unprocessable_entity
  end

  # --- Facebook login -------------------------------------------------------

  def facebook_connect
    state = SecureRandom.hex(16)
    session[:meta_oauth] = { 'state' => state, 'flow_id' => params[:flow_id].presence, 'company' => company_key }
    redirect_to MetaGraph.oauth_url(redirect_uri: oauth_redirect_uri, state: state), allow_other_host: true
  end

  def facebook_callback
    saved = session.delete(:meta_oauth) || {}
    # Settings → Social inbox logs in through this same callback (the one
    # redirect URI registered with Meta) and asks to come back to itself.
    return_to = saved['return_to'].to_s
    back = if return_to.start_with?('/') && !return_to.start_with?('//') then return_to
           elsif saved['flow_id'].present? then lead_flow_path(saved['flow_id'])
           else lead_flows_path
           end

    if params[:error].present?
      return redirect_to back, alert: params[:error_description].presence || 'Facebook connection was cancelled.'
    end
    unless saved['state'].present? && ActiveSupport::SecurityUtils.secure_compare(saved['state'], params[:state].to_s) &&
           saved['company'] == company_key
      return redirect_to back, alert: 'The Facebook connection expired. Please try again.'
    end

    token = MetaGraph.exchange_code(params[:code].to_s, redirect_uri: oauth_redirect_uri)
    me = MetaGraph.new(token[:token]).me
    account = FacebookAccount.find_or_initialize_by(company: company_key, fb_user_id: me['id'].to_s)
    account.update!(name: me['name'], picture_url: me.dig('picture', 'data', 'url'),
                    access_token: token[:token], token_expires_at: token[:expires_at],
                    connected_by_id: current_user.id)

    if saved['flow_id'].present?
      flow = LeadFlow.for_company(company_key).find_by(id: saved['flow_id'])
      flow.update!(facebook_account: account) if flow && flow.facebook_account_id.nil?
    end
    redirect_to back, notice: "Connected Facebook as #{account.name}."
  rescue MetaGraph::Error => e
    redirect_to back, alert: "Facebook connection failed: #{e.message}"
  end

  def facebook_disconnect
    account = FacebookAccount.for_company(company_key).find(params[:account_id])
    in_use = account.lead_flows.active.count
    if in_use.positive?
      return redirect_to lead_flows_path,
                         alert: "#{account.name} still runs #{in_use} active #{'automation'.pluralize(in_use)}. Pause them first."
    end

    account.destroy
    redirect_to lead_flows_path, notice: "Disconnected #{account.name}."
  end

  # GET (JSON) ?account_id
  def facebook_pages
    account = FacebookAccount.for_company(company_key).find(params[:account_id])
    pages = MetaGraph.new(account.access_token).pages.map do |p|
      { id: p['id'], name: p['name'], picture: p.dig('picture', 'data', 'url'),
        can_leads: Array(p['tasks']).intersect?(%w[ADVERTISE MANAGE]) }
    end
    render json: { pages: pages }
  rescue MetaGraph::Error => e
    render json: { error: e.message, reconnect: e.auth? }, status: :unprocessable_entity
  end

  # GET (JSON) ?account_id&page_id
  def facebook_forms
    account = FacebookAccount.for_company(company_key).find(params[:account_id])
    page_token = MetaGraph.new(account.access_token).page(params[:page_id])['access_token']
    forms = MetaGraph.new(page_token).forms(params[:page_id]).map do |f|
      { id: f['id'], name: f['name'], status: f['status'], leads: f['leads_count'], created: f['created_time'] }
    end
    render json: { forms: forms }
  rescue MetaGraph::Error => e
    render json: { error: e.message, reconnect: e.auth? }, status: :unprocessable_entity
  end

  private

  # The tenant this request is on: its database.yml key (e.g. production_ews),
  # which is also what FacebookLeadJob connects to.
  def company_key
    @company_key ||= ApplicationRecord.request_database_env.to_s
  end

  def load_flow
    @flow = LeadFlow.for_company(company_key).find(params[:id])
  end

  def require_automation_admin
    return if current_user.super_admin? || current_user.developer?

    respond_to do |format|
      format.json { render json: { error: 'Only a super admin can manage lead automations.' }, status: :forbidden }
      format.html { redirect_to root_path, alert: 'Only a super admin can manage lead automations.' }
    end
  end

  def require_google_config
    return if GoogleApi.configured?

    redirect_to(params[:flow_id].present? ? lead_flow_path(params[:flow_id]) : lead_flows_path,
                alert: 'Google is not set up on this server yet (GOOGLE_CLIENT_ID / GOOGLE_CLIENT_SECRET).')
  end

  def google_redirect_uri
    ENV['GOOGLE_OAUTH_REDIRECT_URL'].presence || google_callback_lead_flows_url
  end

  # The step's Google account, or renders the error and returns nil.
  def sheet_account
    account = LeadFlowSheet.account(@flow)
    if account.nil? || account.needs_reconnect?
      render json: { error: 'Sign in with Google first.', reconnect: true }, status: :unprocessable_entity
      return nil
    end
    account
  end

  # Sheet settings a plain save may change. Switching the Google account
  # forgets the spreadsheet (the new account can't open it).
  def clean_sheet_settings!(s)
    LeadFlow::SHEET_SPREADSHEET_KEYS.each { |k| s.delete(k) }
    s['sheet_enabled'] = ActiveModel::Type::Boolean.new.cast(s['sheet_enabled']) if s.key?('sheet_enabled')
    s['sheet_tab'] = sheet_tab_name(s['sheet_tab']) if s.key?('sheet_tab')
    return unless s.key?('google_account_id')

    account = GoogleAccount.for_company(company_key).find_by(id: s['google_account_id'])
    s['google_account_id'] = account&.id
    LeadFlow::SHEET_SPREADSHEET_KEYS.each { |k| s[k] = nil } if account&.id.to_s != @flow.settings['google_account_id'].to_s
  end

  # Google forbids : \ / ? * [ ] in tab names.
  def sheet_tab_name(raw)
    raw.to_s.gsub(%r{[:\\/?*\[\]]}, ' ').squeeze(' ').strip.first(90).presence || LeadFlowSheet::DEFAULT_TAB
  end

  def require_meta_config
    return if MetaGraph.configured?

    redirect_to lead_flows_path, alert: 'Facebook is not set up on this server yet (META_APP_ID / META_APP_SECRET).'
  end

  def oauth_redirect_uri
    ENV['META_OAUTH_REDIRECT_URL'].presence || facebook_callback_lead_flows_url
  end

  def clear_trigger!
    @flow.assign_attributes(page_id: nil, page_name: nil, page_picture_url: nil, page_access_token: nil,
                            form_id: nil, form_name: nil, questions: [], status: @flow.active? ? 'paused' : @flow.status)
  end

  def select_page!(page_id)
    old_page, old_token = @flow.page_id, @flow.page_access_token
    if page_id.nil?
      clear_trigger!
    else
      account = @flow.facebook_account
      raise MetaGraph::Error.new('Connect a Facebook account first.', code: 190) if account.nil? || account.needs_reconnect?

      page = MetaGraph.new(account.access_token).page(page_id)
      raise MetaGraph::Error.new('That Page did not give access to its leads. You need to be an admin or advertiser on it.') if page['access_token'].blank?

      @flow.assign_attributes(page_id: page['id'], page_name: page['name'],
                              page_picture_url: page.dig('picture', 'data', 'url'),
                              page_access_token: page['access_token'])
      select_form!(nil)
    end
    unsubscribe_if_unused(old_page, old_token, except: @flow.id) if old_page.present? && old_page != @flow.page_id
  end

  # nil = every form on the Page; the mapping then offers the questions of
  # all its forms.
  def select_form!(form_id)
    token = @flow.page_access_token
    return @flow.assign_attributes(form_id: nil, form_name: nil, questions: []) if token.blank?

    graph = MetaGraph.new(token)
    if form_id
      form = graph.form(form_id)
      @flow.assign_attributes(form_id: form['id'], form_name: form['name'], questions: normalize_questions(form['questions']))
    else
      qs = graph.forms(@flow.page_id).first(25).flat_map { |f| normalize_questions(graph.form(f['id'])['questions']) }
      @flow.assign_attributes(form_id: nil, form_name: nil, questions: qs.uniq { |q| q['key'] })
    end
  end

  # "+ Add field" rows from the builder: { source: 'q:<key>' | 'meta:<key>' |
  # 'fixed', value: (fixed text), label: (fixed only), field: CRM field }.
  # Rows with an unknown source or field are dropped.
  def clean_extras(rows)
    fields = LeadFlow::CRM_FIELD_KEYS
    metas = LeadFlow::META_SOURCES.map(&:first)
    Array(rows).first(LeadFlow::MAX_EXTRAS).filter_map do |row|
      next unless row.respond_to?(:to_h)

      row = row.to_h.stringify_keys
      source = row['source'].to_s
      ok = source == 'fixed' ||
           (source.start_with?('q:') && source.length.between?(3, 125)) ||
           (source.start_with?('meta:') && metas.include?(source.delete_prefix('meta:')))
      next unless ok && fields.include?(row['field'].to_s)

      out = { 'source' => source, 'field' => row['field'].to_s }
      if source == 'fixed'
        out['value'] = row['value'].to_s.strip.first(500)
        out['label'] = row['label'].to_s.strip.first(60).presence
      end
      out.compact
    end
  end

  # The canvas layout: known node ids only, whole numbers within ±20000.
  def clean_positions(raw)
    raw = raw.to_unsafe_h if raw.respond_to?(:to_unsafe_h)
    return {} unless raw.is_a?(Hash)

    raw.stringify_keys.slice(*LeadFlow::NODE_IDS).filter_map do |id, xy|
      next unless xy.is_a?(Array) && xy.size == 2 && xy.all? { |n| n.is_a?(Numeric) || n.to_s.match?(/\A-?\d+(\.\d+)?\z/) }

      [id, xy.map { |n| n.to_f.round.clamp(-20_000, 20_000) }]
    end.to_h
  end

  # The trigger node's output in a test run: one Facebook lead.
  def test_trigger_item(lead_json, answers)
    answers.to_h { |a| [a['key'], a['value']] }.merge(
      'leadgen_id' => lead_json['id'], 'created_time' => lead_json['created_time'], 'form_id' => lead_json['form_id'],
      'campaign_name' => lead_json['campaign_name'], 'adset_name' => lead_json['adset_name'],
      'ad_name' => lead_json['ad_name'], 'platform' => lead_json['platform']
    ).compact_blank
  end

  # The row the Google Sheet node would write for this lead (nothing is sent).
  def test_sheet_row(lead_json, data, answers)
    run = LeadFlowRun.new(
      answers: answers, status: 'test', lead_name: data['name'], leadgen_id: lead_json['id'], created_at: Time.current,
      lead_created_at: (Time.zone.parse(lead_json['created_time'].to_s) rescue nil),
      meta: lead_json.slice('ad_name', 'adset_name', 'campaign_name', 'platform')
    )
    LeadFlowSheet.row_for(@flow, run)
  end

  def normalize_questions(list)
    Array(list).map do |q|
      { 'key' => q['key'].to_s, 'label' => q['label'].presence || q['key'].to_s.humanize, 'type' => q['type'].to_s }
    end
  end

  # Through MetaPageSubscription: the Page's subscription is shared with the
  # Messenger / Instagram inbox, which must keep its fields.
  def subscribe_page!
    MetaPageSubscription.refresh(@flow.page_id, @flow.page_access_token, leadgen: true)
  end

  # Drops 'leadgen' from a Page no other active flow (of any company) still
  # listens to, keeping the inbox's fields. Best effort: a failure only means
  # Meta keeps sending events nobody runs.
  def unsubscribe_if_unused(page_id, token, except: nil)
    return if page_id.blank? || token.blank?
    return if LeadFlow.active.where(page_id: page_id).where.not(id: except).exists?

    MetaPageSubscription.refresh(page_id, token, leadgen: false)
  rescue MetaGraph::Error => e
    Rails.logger.warn("[LeadFlows] unsubscribe #{page_id}: #{e.message}")
  end

  def default_facebook_source_id
    LeadSource.where('LOWER(TRIM(title)) IN (?)', ['facebook', 'facebook ads', 'facebook lead ads', 'meta']).pick(:id)
  end

  # Tenant lists for the action step.
  def crm_options
    titled = ->(model) { model.order(:title).pluck(:id, :title).map { |id, t| { id: id, name: t } } }
    pool_projects = Pool.active.pluck(:lead_project_id).compact.to_set
    {
      lead_sources: titled.call(LeadSource),
      lead_statuses: titled.call(LeadStatus),
      client_statuses: titled.call(ClientStatus),
      deal_types: titled.call(DealType),
      lead_projects: LeadProject.order(:title).pluck(:id, :title).map { |id, t| { id: id, name: t, pool: pool_projects.include?(id) } },
      users: assignable_users.map { |u| { id: u.id, name: u.name.presence || u.email } },
      crm_fields: LeadFlow::CRM_FIELDS.map { |k, label, group| { key: k, label: label, group: group } },
      meta_sources: LeadFlow::META_SOURCES.map { |k, label| { key: k, label: label } }
    }
  end

  # Same people the leads page offers for assignment.
  # Must not be a bare company_type match: a NULL company_type lists every
  # unfiled user of every company (see LeadsController#assignable_agent_users).
  def assignable_users
    ids = current_user.company_member_ids | current_user.visible_team_member_ids
    User.where(id: ids).order(:name).limit(500).to_a
  end

  def preview_lead(data)
    opts = crm_options
    find = ->(list, id) { opts[list].find { |o| o[:id].to_s == id.to_s }&.dig(:name) }
    {
      name: data['name'], phone: data['phone'], email: data['email'], address: data['address'],
      city: data['city_id'] && City.where(id: data['city_id']).pick(:title),
      short_details: data['short_details'], comment: data['comment'],
      source: find.call(:lead_sources, data['lead_source_id']) || 'Facebook',
      status: find.call(:lead_statuses, data['lead_status_id']),
      project: find.call(:lead_projects, data['lead_project_id']),
      assigned_to: find.call(:users, data['assigned_to_id']),
      campaign: data['campaign_name'], ad: data['ad_name']
    }.compact_blank
  end

  def flow_payload(flow)
    account = flow.facebook_account
    {
      id: flow.id, name: flow.name, status: flow.status,
      account: account && { id: account.id, name: account.name, picture: account.picture_url, reconnect: account.needs_reconnect? },
      page: flow.page_id && { id: flow.page_id, name: flow.page_name, picture: flow.page_picture_url },
      form: { id: flow.form_id, name: flow.form_name },
      questions: flow.questions,
      mapping: flow.effective_mapping, auto_mapping: flow.auto_mapping,
      settings: flow.settings,
      issues: flow.setup_issues,
      stats: { runs: flow.runs_count, created: flow.leads_created_count, last_run_at: flow.last_run_at&.iso8601 },
      urls: {
        update: lead_flow_path(flow), toggle: toggle_lead_flow_path(flow), runs: runs_lead_flow_path(flow),
        sync: sync_lead_flow_path(flow), test: test_lead_flow_path(flow),
        sheet_create: sheet_create_lead_flow_path(flow), sheet_pick: sheet_pick_lead_flow_path(flow),
        sheet_test: sheet_test_lead_flow_path(flow)
      }
    }
  end

  def run_payload(run)
    {
      id: run.id, status: run.status, source: run.source, leadgen_id: run.leadgen_id,
      lead_id: run.lead_id, lead_name: run.lead_name, error: run.error, attempts: run.attempts,
      answers: run.answers || [], meta: run.meta || {},
      at: run.created_at.iso8601, lead_created_at: run.lead_created_at&.iso8601,
      lead_url: run.lead_id && "/leads/#{run.lead_id}",
      retry_url: run.done? ? nil : retry_run_lead_flow_path(@flow, run_id: run.id),
      sheet: (run.meta || {})['sheet'],
      sheet_url: run.done? && LeadFlowSheet.enabled?(@flow) ? resend_sheet_lead_flow_path(@flow, run_id: run.id) : nil
    }
  end
end
