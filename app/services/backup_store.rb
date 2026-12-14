require 'aws-sdk-s3'

# The S3 side of the database backups. Objects are laid out company first,
# then by day:
#
#   <prefix>/<company>/<DD-MM-YYYY>/<company>_<DD-MM-YYYY_HH-MM-SS>_dump.sql.gz
#
# Day-month-year, as the owners read dates. S3 lists folders by name, so they
# don't sort by date there; this app sorts by upload time instead.
#
# Every read, download and delete is scoped to one company's folder: the
# System Settings page passes the key back from the browser, and a key outside
# the signed-in company's folder must never be reachable from it.
class BackupStore
  Backup = Struct.new(:key, :company, :date, :name, :size, :at, keyword_init: true)

  class NotConfigured < StandardError; end

  def self.configured?
    BackupSettings.aws_configured?
  end

  def initialize(settings = BackupSettings.settings)
    raise NotConfigured, 'AWS is not set up in Developer Tools > Backup Settings' unless BackupSettings.aws_configured?(settings)

    @settings = settings
  end

  def bucket_name
    @settings[:bucket]
  end

  def company_prefix(company)
    [@settings[:prefix].presence, safe_company(company)].compact.join('/') + '/'
  end

  DATE_FORMAT = '%d-%m-%Y'.freeze

  def key_for(company, time = Time.zone.now)
    "#{company_prefix(company)}#{time.strftime(DATE_FORMAT)}/" \
      "#{safe_company(company)}_#{time.strftime("#{DATE_FORMAT}_%H-%M-%S")}_dump.sql.gz"
  end

  # True only for a key inside this company's folder.
  def owns?(company, key)
    key = key.to_s
    key.start_with?(company_prefix(company)) && !key.split('/').include?('..') && key.end_with?('.gz', '.sql')
  end

  # Uploads in parts for big dumps; encrypted at rest by S3.
  def upload(company, path, time = Time.zone.now)
    key = key_for(company, time)
    bucket.object(key).upload_file(path.to_s, content_type: 'application/gzip', server_side_encryption: 'AES256')
    key
  end

  # This company's backups, newest first.
  def list(company)
    prefix = company_prefix(company)
    client.list_objects_v2(bucket: bucket_name, prefix: prefix).each_page.flat_map(&:contents).filter_map do |object|
      next unless owns?(company, object.key)

      parts = object.key.delete_prefix(prefix).split('/')
      Backup.new(key: object.key, company: company, date: folder_date(parts.first), name: parts.last,
                 size: object.size, at: object.last_modified.in_time_zone)
    end.sort_by(&:at).reverse
  end

  # A link that downloads the file straight from S3 for 10 minutes, so a big
  # dump never streams through the web server.
  def download_url(company, key)
    guard!(company, key)
    bucket.object(key).presigned_url(:get, expires_in: 600,
                                           response_content_disposition: "attachment; filename=\"#{File.basename(key)}\"")
  end

  def download_to(company, key, path)
    guard!(company, key)
    bucket.object(key).download_file(path.to_s)
    path
  end

  def delete(company, key)
    guard!(company, key)
    bucket.object(key).delete
  end

  # Deletes this company's backups older than `days` days; 0 keeps everything.
  # Never deletes the newest one, however old, so a company that stopped being
  # backed up still has its last copy.
  def prune(company, days)
    return [] unless days.to_i.positive?

    cutoff = days.to_i.days.ago
    old = list(company).drop(1).select { |backup| backup.at < cutoff }
    old.each_slice(1000) do |batch|
      client.delete_objects(bucket: bucket_name, delete: { objects: batch.map { |backup| { key: backup.key } }, quiet: true })
    end
    old
  end

  # Writes, reads back and deletes a tiny object: proves the keys, region,
  # bucket and permissions all work before a 2 GB dump depends on them.
  def test!
    key = "#{@settings[:prefix].presence&.+('/')}.moc-connection-test-#{SecureRandom.hex(4)}"
    bucket.object(key).put(body: 'ok', server_side_encryption: 'AES256')
    bucket.object(key).get.body.read
    client.list_objects_v2(bucket: bucket_name, prefix: @settings[:prefix].to_s, max_keys: 1)
    bucket.object(key).delete
    true
  end

  private

  # "09-10-2026"; also reads the YYYY-MM-DD folders written before the switch.
  def folder_date(name)
    Date.strptime(name.to_s, DATE_FORMAT)
  rescue Date::Error
    Date.iso8601(name.to_s) rescue nil
  end

  def guard!(company, key)
    raise ArgumentError, 'That backup does not belong to this company' unless owns?(company, key)
  end

  # Tenant keys are plain identifiers already; this only stops a stray slash
  # from opening another folder.
  def safe_company(company)
    company.to_s.gsub(/[^A-Za-z0-9_\-]/, '_')
  end

  def client
    @client ||= Aws::S3::Client.new(region: @settings[:region], access_key_id: @settings[:access_key_id],
                                    secret_access_key: @settings[:secret_access_key])
  end

  def bucket
    @bucket ||= Aws::S3::Resource.new(client: client).bucket(bucket_name)
  end
end
