# The lead board (/leads/board): a Trello-style view with one column per lead
# status.
#
# leads.board_position     where a card sits in its column. NULL until the
#                          card is first dragged; the board then orders by
#                          COALESCE(board_position, -id), so untouched leads
#                          keep showing newest first and a dragged card is
#                          given a value between its two neighbours.
# lead_statuses.position   the left-to-right order of the columns.
#
# Tenant schemas differ, so every step is guarded on its own (MySQL does not
# roll DDL back; a half-run must finish on a retry).
class AddBoardPositionsToLeads < ActiveRecord::Migration[7.1]
  def up
    if table_exists?(:leads)
      add_column :leads, :board_position, :decimal, precision: 24, scale: 10 unless column_exists?(:leads, :board_position)
      unless index_exists?(:leads, %i[lead_status_id board_position])
        add_index :leads, %i[lead_status_id board_position]
      end
    end

    return unless table_exists?(:lead_statuses)

    add_column :lead_statuses, :position, :integer unless column_exists?(:lead_statuses, :position)
  end

  def down
    if table_exists?(:leads)
      remove_index :leads, %i[lead_status_id board_position] if index_exists?(:leads, %i[lead_status_id board_position])
      remove_column :leads, :board_position if column_exists?(:leads, :board_position)
    end

    return unless table_exists?(:lead_statuses)

    remove_column :lead_statuses, :position if column_exists?(:lead_statuses, :position)
  end
end
