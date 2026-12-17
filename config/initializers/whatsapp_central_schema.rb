# frozen_string_literal: true

# WhatsApp models use the primary DB for this env (WhatsappSetting.establish_connection).
# Migration versions are sometimes recorded without the tables existing (restore, partial migrate).
Rails.application.config.after_initialize do
  next unless defined?(WhatsappSetting)

  ready = WhatsappSetting.schema_ready?
  next if ready

  if Rails.env.development? || Rails.env.test?
    Rails.logger.warn('[whatsapp] Central tables missing on %s; running whatsapp:ensure_schema' %
                      WhatsappSetting.connection_db_config.database)
    Rails.application.load_tasks
    Rake::Task['whatsapp:ensure_schema'].reenable
    Rake::Task['whatsapp:ensure_schema'].invoke
  else
    Rails.logger.error('[whatsapp] Central tables missing; run rake whatsapp:ensure_schema on the primary DB')
  end
rescue StandardError => e
  Rails.logger.warn("[whatsapp] Could not ensure central schema: #{e.class}: #{e.message}")
end