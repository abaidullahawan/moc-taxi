# Where PDF / CSV exports live, and for how long.
#
#   storage/exports/<pdfs|csvs>/<company>/<table>_controller/<file>
#   storage/exports/jobs/<token>.json          an export being generated
#   storage/exports/jobs/<token>.progress.json how far the job has got
#   storage/exports/jobs/<token>.status.json   its outcome, polled by the page
#   storage/exports/jobs/meta/<company>/<user>/<token>.json
#                                              who asked for it and what it is,
#                                              for the navbar's Downloads list
#
# Exports used to be written under public/pdfs and public/csvs, where the web
# server hands them to anyone with the URL -- no login -- and the names are a
# timestamp away from guessable. That directory is also inside each release, so
# a file vanished two deploys later. storage/ is a Capistrano linked_dir, so it
# survives deploys, and nothing under it is served except through
# ExportsController / ExportFiles#download_file, which check the session.
#
# Files are kept for RETENTION and removed by `rake exports:prune` (nightly,
# config/schedule.rb). The legacy public/ directories are still READ and pruned
# so exports made before the move keep showing in the Reports tab until they
# age out, and then are gone from public/ for good.
module ExportStore
  RETENTION = 7.days
  KINDS = { pdf: 'pdfs', csv: 'csvs' }.freeze

  module_function

  def root
    Rails.root.join('storage', 'exports')
  end

  def jobs_dir
    root.join('jobs')
  end

  def dir(kind, company, controller_dir)
    root.join(KINDS.fetch(kind.to_sym), safe(company), safe(controller_dir))
  end

  def legacy_dir(kind, company, controller_dir)
    Rails.root.join('public', KINDS.fetch(kind.to_sym), safe(company), safe(controller_dir))
  end

  # Writes an export and returns its path.
  def write(kind, company, controller_dir, file_name, content)
    directory = dir(kind, company, controller_dir)
    FileUtils.mkdir_p(directory)
    path = directory.join(safe(file_name))
    File.binwrite(path, content)
    path
  end

  # Every saved export of this kind for the Reports tab: the private store plus
  # anything still left in the legacy public directory.
  def paths(kind, company, controller_dir)
    [dir(kind, company, controller_dir), legacy_dir(kind, company, controller_dir)]
      .flat_map { |directory| Dir.glob(directory.join("*.#{kind}")) }
  end

  # The saved file called file_name, or nil. The kind comes from the extension.
  # file_name arrives from a query string: it is reduced to a bare file name
  # first, so "../../config/database.yml" cannot climb out of the directory --
  # the per-controller download_file actions this replaces joined it on as-is.
  def find(company, controller_dir, file_name)
    name = safe(file_name)
    kind = File.extname(name).delete('.').downcase.to_sym
    return nil unless KINDS.key?(kind)

    [dir(kind, company, controller_dir), legacy_dir(kind, company, controller_dir)]
      .map { |directory| directory.join(name) }
      .find { |path| File.file?(path) }
  end

  # --- background exports --------------------------------------------------

  def write_job(token, payload)
    FileUtils.mkdir_p(jobs_dir)
    # The job file can hold a whole document's HTML; the status poll only
    # needs to know whose it is, so that is kept beside it (job_company).
    atomic_write(owner_path(token), 'company' => payload['company']) if payload['company']
    File.write(job_path(token), JSON.generate(payload))
  end

  # The company a job belongs to, without parsing the job file itself.
  def job_company(token)
    read_json(owner_path(token))&.dig('company') || read_job(token)&.dig('company')
  end

  def read_job(token)
    path = job_path(token)
    File.file?(path) ? JSON.parse(File.read(path)) : nil
  end

  def finish_job(token, status)
    FileUtils.mkdir_p(jobs_dir)
    atomic_write(status_path(token), status.merge('finished_at' => Time.current.iso8601))
    FileUtils.rm_f(job_path(token))
    FileUtils.rm_f(progress_path(token))
    FileUtils.rm_f(owner_path(token))
  end

  # 'pending' covers both queued and running; a running job also carries
  # 'percent' and 'phase' (see PdfExportProgress).
  def job_status(token)
    path = status_path(token)
    return read_json(path) if File.file?(path)
    return { 'state' => 'pending' }.merge(read_json(progress_path(token)) || {}) if File.file?(job_path(token))

    nil
  end

  # Written several times a second while wkhtmltopdf runs and read by every
  # poll, so it is replaced atomically: a reader never sees half a file.
  def write_progress(token, percent:, phase:)
    FileUtils.mkdir_p(jobs_dir)
    atomic_write(progress_path(token), 'percent' => percent, 'phase' => phase)
  end

  def atomic_write(path, data)
    tmp = "#{path}.#{Process.pid}.#{Thread.current.object_id}.tmp"
    File.write(tmp, JSON.generate(data))
    File.rename(tmp, path)
  end

  # --- repeat requests (BackgroundPdf) --------------------------------------

  def remember_request(key, token)
    FileUtils.mkdir_p(jobs_dir.join('requests'))
    atomic_write(jobs_dir.join('requests', "#{safe_token(key)}.json"), 'token' => token)
  end

  # The token queued for this same request, to answer a repeat with the same
  # job: still rendering and asked for in the last `within`, or already
  # finished but asked for in the last `ready_within`. A finished PDF is not
  # reused beyond that -- someone who edits an invoice and prints it again a
  # minute later must get the new one. A failed or vanished job never is.
  def recent_request(key, within:, ready_within: 5.seconds)
    path = jobs_dir.join('requests', "#{safe_token(key)}.json")
    return nil unless File.file?(path)

    asked = File.mtime(path)
    token = read_json(path)&.dig('token')
    case token && job_status(token)&.dig('state')
    when 'pending' then token if asked > within.ago
    when 'ready' then token if asked > ready_within.ago
    end
  end

  # --- the navbar's Downloads list -----------------------------------------

  # Kept apart from the job file, which holds every exported record and can
  # be megabytes: the list is read on every page, and only needs these fields.
  def write_meta(token, company:, user_id:, attrs:)
    directory = meta_dir(company, user_id)
    FileUtils.mkdir_p(directory)
    File.write(directory.join("#{safe_token(token)}.json"),
               JSON.generate(attrs.merge('token' => safe_token(token), 'queued_at' => Time.current.iso8601)))
  end

  # This user's exports in this company, newest first, each merged with its
  # current state: queued / running (with percent) / ready / failed, stalled
  # (see STALLED_*), or expired when the job vanished without an outcome.
  def user_exports(company, user_id, limit: 50)
    return [] if company.blank? || user_id.blank?

    Dir.glob(meta_dir(company, user_id).join('*.json'))
       .filter_map { |path| read_json(path) }
       .sort_by { |meta| meta['queued_at'].to_s }
       .reverse
       .first(limit)
       .map { |meta| meta.merge(export_state(meta['token'], queued_at: meta['queued_at'])) }
  end

  # A job Sidekiq never picked up (worker down), or one whose worker died
  # mid-render, would otherwise sit at "queued"/"running" forever -- and keep
  # every page polling for it.
  STALLED_QUEUED = 15.minutes
  STALLED_RUNNING = 10.minutes

  def export_state(token, queued_at: nil)
    status = job_status(token)
    return { 'state' => 'expired' } if status.nil?
    return status unless status['state'] == 'pending'

    if status.key?('percent')
      stalled = File.mtime(progress_path(token)) < STALLED_RUNNING.ago rescue false
      status.merge('state' => stalled ? 'stalled' : 'running')
    else
      stalled = queued_at.present? && (Time.zone.parse(queued_at.to_s) < STALLED_QUEUED.ago rescue false)
      status.merge('state' => stalled ? 'stalled' : 'queued')
    end
  end

  def meta_dir(company, user_id)
    jobs_dir.join('meta', safe(company), safe(user_id.to_s))
  end

  def read_json(path)
    JSON.parse(File.read(path))
  rescue Errno::ENOENT, JSON::ParserError
    nil
  end

  def job_path(token)
    jobs_dir.join("#{safe_token(token)}.json")
  end

  def status_path(token)
    jobs_dir.join("#{safe_token(token)}.status.json")
  end

  def progress_path(token)
    jobs_dir.join("#{safe_token(token)}.progress.json")
  end

  def owner_path(token)
    jobs_dir.join("#{safe_token(token)}.owner.json")
  end

  # --- retention -----------------------------------------------------------

  # Deletes every export, job file and legacy public export last written before
  # `before`. Returns how many files went.
  def prune!(before: RETENTION.ago)
    roots = [root] + KINDS.values.map { |sub| Rails.root.join('public', sub) }
    removed = 0
    roots.each do |base|
      Dir.glob(base.join('**', '*')).each do |path|
        next unless File.file?(path) && File.mtime(path) < before

        File.delete(path)
        removed += 1
      end
    end
    removed
  end

  # --- helpers -------------------------------------------------------------

  def safe(segment)
    name = File.basename(segment.to_s)
    raise ArgumentError, "unsafe path segment: #{segment.inspect}" if name.blank? || name.start_with?('.')

    name
  end

  def safe_token(token)
    token.to_s.gsub(/[^A-Za-z0-9_-]/, '').presence || raise(ArgumentError, 'blank export token')
  end
end
