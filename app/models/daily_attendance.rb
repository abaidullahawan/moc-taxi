# frozen_string_literal: true

# Daily Attendance Model
class DailyAttendance < ApplicationRecord
  belongs_to :attendance
  belongs_to :staff

  before_validation :clear_times_when_on_leave
  after_update :update_total_time
  after_create :update_total_time

  # :leave when marked on leave; :present when checked in; otherwise :absent.
  def attendance_mark
    return :leave if on_leave?
    return :present if check_in.present?

    :absent
  end

  def absent?
    attendance_mark == :absent
  end

  # The mark-attendance form posts an HTML5 time_field ("HH:MM"); the older
  # time_select hash (hour/minute keys 4 and 5) still arrives from legacy
  # markup; the live check-in screen (Restaurant::StaffAttendance) sends the
  # time itself.
  def check_in=(value)
    self[:check_in] = parse_attendance_time(value)
  end

  def check_out=(value)
    self[:check_out] = parse_attendance_time(value)
  end

  def parse_attendance_time(value)
    if value.is_a?(Hash) && value[4].present? && value[5].present?
      today = Date.current
      Time.zone.local(today.year, today.month, today.day, value[4].to_i, value[5].to_i)
    elsif value.is_a?(Time) || value.is_a?(ActiveSupport::TimeWithZone) || value.is_a?(DateTime)
      value
    elsif value.is_a?(String) && value.match?(/\A\d{1,2}:\d{2}(:\d{2})?\z/)
      hour, minute, = value.split(':').map(&:to_i)
      today = Date.current
      Time.zone.local(today.year, today.month, today.day, hour, minute)
    end
  end
  private :parse_attendance_time

  def clear_times_when_on_leave
    return unless on_leave?

    self.check_in = nil
    self.check_out = nil
    self.total_time = nil
  end
  private :clear_times_when_on_leave

  def update_total_time
    return if on_leave? || check_in.blank? || check_out.blank?

    difference = check_out - check_in
    total_time = Time.at(difference).utc.strftime('%H hours and %M minutes')
    update_column(:total_time, total_time)
  end
end

