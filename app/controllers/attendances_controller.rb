# frozen_string_literal: true

# Attendances Controller — Mobile Shop and Taxi staff register. FastFood uses
# Restaurant → Staff check-in for the live tap screen.
class AttendancesController < ApplicationController
  include PdfCsvGeneralMethod

  before_action :ensure_attendance_sys_type
  before_action :check_access
  before_action :set_attendance, only: %i[show edit update destroy]
  before_action :set_staff, only: %i[edit new index show_staff]


  require 'tempfile'
  require 'csv'
  # GET /attendances
  # GET /attendances.json
  def index
    if params[:q].present?
      params[:q][:date_gteq] = params[:q][:date_gteq]&.to_date&.beginning_of_day
      params[:q][:date_lteq] = params[:q][:date_lteq]&.to_date&.end_of_day
    end
    @q = Attendance.includes(daily_attendances: :staff).order('date desc').ransack(params[:q])
    @attendances = @q.result.page(params[:page]).per(25)
    @starting_number = 1 + 25 * ([params[:page].to_i, 1].max - 1)

    request.format = 'pdf' if params[:submit_pdf].present?
    respond_to do |format|
      format.html
      format.pdf do
        @attendances_pdf = @q.result
        render pdf: "Attendance by date",
               layout: 'pdf.html',
               page_size: 'A4',
               orientation: 'Landscape',
               margin_top: '0',
               margin_right: '0',
               margin_bottom: '0',
               margin_left: '0',
               footer: { right: '[page] of [topage]' },
               encoding: 'UTF-8',
               show_as_html: (params[:debug].present? || false)
      end
    end
  end

  def show_staff
    if params[:q].present?
      params[:q][:attendance_date_gteq] = params[:q][:attendance_date_gteq]&.to_date&.beginning_of_day
      params[:q][:attendance_date_lteq] = params[:q][:attendance_date_lteq]&.to_date&.end_of_day
      @q = DailyAttendance.includes(:attendance, :staff).order('attendances.date desc').ransack(params[:q])
    else
      @q = DailyAttendance.includes(:attendance, :staff).order('attendances.date desc').where('attendances.date': DateTime.now.beginning_of_day..DateTime.now.to_date&.end_of_day).ransack(params[:q])
    end
    @attendances = @q.result.page(params[:page]).per(25)
    @starting_number = 1 + 25 * ([params[:page].to_i, 1].max - 1)
    @salary_rows, @salary_totals = attendance_salary_for_range
    @pdf_tab = %w[attendance salary].include?(params[:tab].to_s) ? params[:tab].to_s : 'attendance'
    @pdf_from, @pdf_to = salary_range_dates

    request.format = 'pdf' if params[:submit_pdf].present?
    respond_to do |format|
      format.html
      format.pdf do
        @attendances_pdf = @q.result.includes(:attendance, :staff)
        title = @pdf_tab == 'salary' ? 'Attendance Salary' : 'Attendance Sheet'
        render pdf: title,
               template: 'attendances/show_staff',
               layout: 'pdf.html',
               page_size: 'A4',
               orientation: 'Landscape',
               margin_top: '0',
               margin_right: '0',
               margin_bottom: '0',
               margin_left: '0',
               footer: { right: '[page] of [topage]' },
               encoding: 'UTF-8',
               show_as_html: (params[:debug].present? || false)
      end
    end
  end

  # GET /attendances/1
  # GET /attendances/1.json
  def show; end

  # GET /attendances/new
  def new
    @attendance = Attendance.new
    staff_ids = @staffs.pluck(:id)
    staff_ids.each do |staff_id|
      @attendance.daily_attendances.build(staff_id: staff_id)
    end
  end

  # GET /attendances/1/edit
  def edit; end

  # POST /attendances
  # POST /attendances.json
  def create
    @attendance = Attendance.new(attendance_params)
    respond_to do |format|
      if @attendance.save
        format.html { redirect_to show_staff_attendances_path, notice: 'Attendance was successfully marked.' }
      else
        format.html { redirect_to request.referrer, alert: @attendance.errors.full_messages[0] }
      end
    end
  end

  # PATCH/PUT /attendances/1
  # PATCH/PUT /attendances/1.json
  def update
    respond_to do |format|
      if @attendance.update(attendance_params)
        format.html { redirect_to attendances_path, notice: 'Attendance was successfully updated.' }
      else
        format.html { redirect_to request.referrer, alert: @attendance.errors.full_messages[0] }
      end
    end
  end

  # DELETE /attendances/1
  # DELETE /attendances/1.json
  def destroy
    @attendance.destroy
    respond_to do |format|
      format.html { redirect_to attendances_url, notice: 'Attendance was successfully destroyed.' }
      format.json { head :no_content }
      format.js   { render layout: false }
    end
  end

  private

  def ensure_attendance_sys_type
    return if %w[MobileShop Taxi].include?(@pos_setting&.sys_type.to_s)

    redirect_to dashboard_path, alert: 'Your system does not have this module'
  end

  # Use callbacks to share common setup or constraints between actions.
  def set_attendance
    @attendance = Attendance.find(params[:id])
  end

  # Never trust parameters from the scary internet, only allow the white list through.
  def attendance_params
    params.require(:attendance).permit(:date, :comment,
                                       daily_attendances_attributes: %i[id check_in check_out total_time comment
                                                                        on_leave staff_id attendance_id _destroy])
  end

  def set_staff
    # Same roster as Staff list / Salary Calculation (all non-archived staff).
    @staffs = Staff.order(:name)
  end

  # Display-only earned salary for the Attendance Sheet "Salary" tab.
  # Does not write to SalaryCalculation / SalaryDetail.
  # Formula: (monthly_salary ÷ days_in_month) × present_days
  # Present = distinct attendance dates with a check-in (leave/absent excluded).
  def attendance_salary_for_range
    from, to = salary_range_dates
    month_days = from.end_of_month.day
    staffs = salary_staff_scope
    present_by_staff = present_days_by_staff(staffs.map(&:id), from, to)

    rows = staffs.map do |staff|
      days = present_by_staff[staff.id].to_i
      monthly = staff.staff_salary_or_wage.to_f
      earned = month_days.positive? ? (monthly / month_days) * days : 0.0
      { staff: staff, days: days, monthly: monthly, earned: earned, month_days: month_days }
    end

    totals = {
      days: rows.sum { |r| r[:days] },
      monthly: rows.sum { |r| r[:monthly] },
      earned: rows.sum { |r| r[:earned] }
    }
    [rows, totals]
  end

  def salary_range_dates
    raw = params[:q] || {}
    from = raw[:attendance_date_gteq].presence&.to_date || Date.current
    to = raw[:attendance_date_lteq].presence&.to_date || Date.current
    from, to = to, from if from > to
    [from, to]
  end

  def salary_staff_scope
    staff_id = params.dig(:q, :staff_id_eq).presence
    scope = @staffs.order(:name)
    staff_id.present? ? scope.where(id: staff_id) : scope
  end

  def present_days_by_staff(staff_ids, from, to)
    return {} if staff_ids.blank?

    # Distinct dates per staff (same day marked twice still counts once).
    grouped = Hash.new { |h, id| h[id] = [] }
    DailyAttendance.joins(:attendance)
                   .where(staff_id: staff_ids)
                   .where(attendances: { date: from.beginning_of_day..to.end_of_day })
                   .where.not(check_in: nil)
                   .pluck('daily_attendances.staff_id', 'attendances.date')
                   .each { |sid, date| grouped[sid] << date.to_date }

    grouped.transform_values { |dates| dates.uniq.size }
  end
end

