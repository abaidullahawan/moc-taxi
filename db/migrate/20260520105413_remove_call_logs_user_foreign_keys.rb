class RemoveCallLogsUserForeignKeys < ActiveRecord::Migration[6.1]
  def up
    drop_call_logs_fks
  end

  def down
    # No-op: we don't want to recreate cross-DB FKs that the multi-tenant
    # architecture can't actually satisfy.
  end

  private

  def drop_call_logs_fks
    return unless table_exists?(:call_logs)

    fks = connection.foreign_keys(:call_logs)

    fks.each do |fk|
      next unless %w[users sys_users].include?(fk.to_table.to_s)

      say "Dropping FK on call_logs -> #{fk.to_table} (name: #{fk.name})"
      execute("ALTER TABLE `call_logs` DROP FOREIGN KEY `#{fk.name}`")
    end
  end
end
