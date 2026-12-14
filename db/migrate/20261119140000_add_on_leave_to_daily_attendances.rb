# frozen_string_literal: true

class AddOnLeaveToDailyAttendances < ActiveRecord::Migration[6.1]
  def change
    add_column :daily_attendances, :on_leave, :boolean, default: false, null: false
  end
end
