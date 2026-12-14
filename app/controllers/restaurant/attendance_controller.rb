# frozen_string_literal: true

module Restaurant
  # Staff check-in: every active staff member with where they stand today --
  # not in yet, on shift (and for how long), or done -- and one tap to check
  # in or out (Restaurant::StaffAttendance). The last tap can be undone for a
  # few minutes; anything older is corrected in the attendance register.
  class AttendanceController < BaseController
    before_action :require_can_create, only: %i[check_in check_out undo]

    def show
      @staffs = staff_scope.includes(:department).order(:name).to_a
      shifts = DailyAttendance.where(staff_id: @staffs.map(&:id)).where.not(check_in: nil)
                              .where(check_in: [StaffAttendance::OPEN_FOR.ago, Time.current.beginning_of_day].min..)
                              .order(:check_in).to_a.group_by(&:staff_id)
      @open = {}
      @today = {}
      @staffs.each do |staff|
        mine = shifts.fetch(staff.id, [])
        @open[staff.id] = mine.reverse.find { |shift| shift.check_out.nil? && shift.check_in >= StaffAttendance::OPEN_FOR.ago }
        @today[staff.id] = mine.select { |shift| shift.check_in >= Time.current.beginning_of_day }
      end
      # On shift first (longest in first), then not in yet, then done for the day.
      @staffs = @staffs.sort_by.with_index do |staff, index|
        if @open[staff.id] then [0, @open[staff.id].check_in.to_i, index]
        elsif @today[staff.id].empty? then [1, 0, index]
        else [2, 0, index]
        end
      end
      @undo = flash[:attendance_undo]
    end

    def check_in
      staff = find_staff
      shift = StaffAttendance.check_in!(staff)
      done("#{staff.name} checked in at #{shift.check_in.strftime('%I:%M %p')}", shift, 'in')
    end

    def check_out
      staff = find_staff
      shift = StaffAttendance.check_out!(staff)
      done("#{staff.name} checked out at #{shift.check_out.strftime('%I:%M %p')} · #{worked(shift)}", shift, 'out')
    end

    def undo
      shift = DailyAttendance.find_by(id: params[:shift_id]) or raise Restaurant::Error, 'Nothing to undo'
      StaffAttendance.undo!(shift, params[:kind])
      redirect_to restaurant_attendance_path, notice: "Undone: #{shift.staff&.name} is #{params[:kind] == 'out' ? 'on shift again' : 'not checked in'}."
    end

    private

    def find_staff
      staff_scope.find(params.require(:staff_id))
    end

    # Who the Staff page lists as active (StaffsController#index): agents
    # included -- they are staff too -- and deleted ones not.
    def staff_scope
      Staff.where(deleted: false, staff_type: 'active')
    end

    # Back to the screen, saying what was done, with Undo.
    def done(message, shift, kind)
      flash[:attendance_undo] = { 'message' => message, 'shift_id' => shift.id, 'kind' => kind }
      redirect_to restaurant_attendance_path
    end

    def worked(shift)
      helpers.rst_duration(shift.check_out - shift.check_in)
    end
  end
end
