# frozen_string_literal: true

module Restaurant
  # Staff checking in and out as they arrive and leave (the Staff check-in
  # screen, Restaurant::AttendanceController). It writes the same rows as the
  # attendance register (AttendancesController): one ::Attendance per day, a
  # DailyAttendance per shift with check_in / check_out, and DailyAttendance
  # works out total_time. So a shift checked in here shows in the register's
  # history and can be corrected there.
  #
  # A shift is open from check-in until check-out. One left open more than
  # OPEN_FOR (nobody checked the person out) no longer counts as on shift:
  # the next check-in starts a new one, and the old one is fixed in the
  # register. A mistaken tap can be taken back for UNDO_WITHIN.
  #
  #   Restaurant::StaffAttendance.check_in!(staff)
  #   Restaurant::StaffAttendance.check_out!(staff)
  #   Restaurant::StaffAttendance.undo!(shift, :in)
  class StaffAttendance
    OPEN_FOR = 20.hours
    UNDO_WITHIN = 5.minutes

    class << self
      # The shift staff is on now, if any.
      def open_shift(staff)
        DailyAttendance.where(staff_id: staff.id, check_out: nil)
                       .where(check_in: OPEN_FOR.ago..).order(check_in: :desc).first
      end

      def check_in!(staff, at: Time.current)
        staff.with_lock do
          raise Error, "#{staff.name} is already checked in" if open_shift(staff)

          sheet = day_sheet(at)
          # The register's own blank row for the day, when it was made first.
          shift = sheet.daily_attendances.find_by(staff_id: staff.id, check_in: nil, check_out: nil) ||
                  sheet.daily_attendances.build(staff: staff)
          shift.check_in = at
          shift.save!
          shift
        end
      end

      def check_out!(staff, at: Time.current)
        staff.with_lock do
          shift = open_shift(staff) or raise Error, "#{staff.name} is not checked in"
          shift.check_out = at
          shift.save!
          shift
        end
      end

      # Takes back the last tap: a check-in (the shift goes, or the register's
      # row it filled is blank again) or a check-out (the shift is open again).
      def undo!(shift, kind)
        case kind.to_s
        when 'in'
          stamp = shift.check_in
          raise Error, 'That check-in has been checked out since' if shift.check_out
        when 'out'
          stamp = shift.check_out
        else
          raise Error, 'Nothing to undo'
        end
        raise Error, 'Too late to undo: correct it in the attendance register' if stamp.nil? || stamp < UNDO_WITHIN.ago

        if kind.to_s == 'out'
          shift.update_columns(check_out: nil, total_time: nil, updated_at: Time.current)
        elsif shift.created_at >= UNDO_WITHIN.ago
          shift.destroy!
        else
          shift.update_columns(check_in: nil, total_time: nil, updated_at: Time.current)
        end
      end

      # The day's ::Attendance, made when the first person checks in. One per
      # day (Attendance validates it); two tills checking in at once both end
      # up on the one that was saved.
      def day_sheet(at = Time.current)
        ::Attendance.find_by(date: at.all_day) || ::Attendance.create!(date: at.beginning_of_day)
      rescue ActiveRecord::RecordInvalid
        ::Attendance.find_by!(date: at.all_day)
      end
    end
  end
end
