# frozen_string_literal: true

# Where a call went from and to: call_logs.phone_number has always been the
# other party; own_number is the company's side (the agent's SIM, or the
# WhatsApp number the call was on), and channel how the call was made
# (phone, whatsapp or manual). Per company database. Guarded, so it can be
# run again on a tenant that already has the columns.
class AddOwnNumberAndChannelToCallLogs < ActiveRecord::Migration[7.1]
  def up
    add_column :call_logs, :own_number, :string, limit: 30 unless column_exists?(:call_logs, :own_number)
    add_column :call_logs, :channel, :string, limit: 20 unless column_exists?(:call_logs, :channel)
    # One WhatsApp call makes one log line, however often its end is reported.
    add_column :call_logs, :external_id, :string, limit: 128 unless column_exists?(:call_logs, :external_id)
    unless index_exists?(:call_logs, :external_id, name: 'index_call_logs_on_external_id')
      add_index :call_logs, :external_id, unique: true, name: 'index_call_logs_on_external_id'
    end
    add_index :call_logs, :own_number unless index_exists?(:call_logs, :own_number)
  end

  def down
    remove_index :call_logs, name: 'index_call_logs_on_external_id', if_exists: true
    remove_index :call_logs, :own_number, if_exists: true
    remove_column :call_logs, :external_id, if_exists: true
    remove_column :call_logs, :channel, if_exists: true
    remove_column :call_logs, :own_number, if_exists: true
  end
end
