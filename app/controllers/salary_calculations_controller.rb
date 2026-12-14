# frozen_string_literal: true

# Monthly Salary Calculation worksheet — Mobile Shop only. Lists the same
# staff as the Staff index (all non-archived rows: any staff_type / is_agent),
# with monthly rate and advance from the staff record; payable salary defaults
# from present days, lunch and overtime are typed in and saved per staff per month.
# Attendance days come from DailyAttendance for the selected month.
# Balance = payable salary + lunch + overtime − advance.
class SalaryCalculationsController < ApplicationController
  before_action :ensure_mobile_shop
  before_action :check_access
  before_action :set_month


  def index
    # Match Staff list: every non-soft-deleted staff (acts_as_paranoid).
    @staffs = Staff.order(:name)
    @staff_ids = Array.wrap(params[:staff_id]).map(&:presence).compact
    listed = @staffs
    listed = listed.where(id: @staff_ids) if @staff_ids.any?

    calcs = SalaryCalculation.for_month(@month_on).index_by(&:staff_id)
    attendance = attendance_stats_for_month(listed.map(&:id))

    @rows = listed.map do |staff|
      calc = calcs[staff.id] || SalaryCalculation.new(
        staff: staff,
        month_on: @month_on,
        lunch_payment: 0,
        overtime: 0
      )
      build_row(staff, calc, attendance[staff.id])
    end

    @totals = {
      days: @rows.sum { |r| r[:days] },
      monthly: @rows.sum { |r| r[:monthly] },
      payable: @rows.sum { |r| r[:payable] },
      lunch: @rows.sum { |r| r[:lunch] },
      overtime: @rows.sum { |r| r[:overtime] },
      gross: @rows.sum { |r| r[:gross] },
      advance: @rows.sum { |r| r[:advance] },
      balance: @rows.sum { |r| r[:balance] }
    }

    request.format = 'pdf' if params[:submit_pdf].present?
    respond_to do |format|
      format.html
      format.pdf do
        render pdf: "Salary Calculation #{@month_on.strftime('%B %Y')}",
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

  # Saves payable salary, lunch, and overtime for every posted staff row for the month.
  def bulk_update
    unless check_can_update(@module_permission)
      redirect_to salary_calculations_path(
                    month: params[:month], tab: 'entry', **staff_filter_redirect_params
                  ),
                  alert: 'You are not authorized to update.'
      return
    end

    rows = permitted_rows
    saved = 0
    errors = []

    rows.each do |staff_id, attrs|
      staff = Staff.find_by(id: staff_id)
      next if staff.blank?

      calc = SalaryCalculation.find_or_initialize_by(staff_id: staff.id, month_on: @month_on)
      payable = attrs[:payable_salary] || attrs['payable_salary']
      lunch = attrs[:lunch_payment] || attrs['lunch_payment']
      ot = attrs[:overtime] || attrs['overtime']
      calc.payable_salary = payable.presence || 0
      calc.lunch_payment = lunch.presence || 0
      calc.overtime = ot.presence || 0

      if calc.save
        saved += 1
      else
        errors << "#{staff.name}: #{calc.errors.full_messages.to_sentence}"
      end
    end

    redirect_opts = { month: @month_param, tab: 'entry' }.merge(staff_filter_redirect_params)
    if errors.any?
      redirect_to salary_calculations_path(redirect_opts),
                  alert: "Saved #{saved}. #{errors.first(3).join(' ')}"
    else
      redirect_to salary_calculations_path(redirect_opts),
                  notice: "Salary calculation saved for #{@month_on.strftime('%B %Y')} (#{saved} staff)."
    end
  end

  private

  def ensure_mobile_shop
    return if @pos_setting&.sys_type == 'MobileShop'

    redirect_to dashboard_path, alert: 'Your system does not have this module'
  end

  def set_month
    raw = params[:month].presence || params.dig(:q, :month).presence
    @month_on = if raw.present?
                  Date.strptime(raw.to_s, '%Y-%m').beginning_of_month
                else
                  Date.current.beginning_of_month
                end
    @month_param = @month_on.strftime('%Y-%m')
  rescue ArgumentError
    @month_on = Date.current.beginning_of_month
    @month_param = @month_on.strftime('%Y-%m')
  end

  def staff_filter_redirect_params
    ids = Array.wrap(params[:staff_id]).map(&:presence).compact
    ids.any? ? { staff_id: ids } : {}
  end

  def permitted_rows
    raw = params[:rows]
    return {} if raw.blank?

    raw.permit!.to_h
  end

  # Days = distinct attendance dates with a check-in in the selected month.
  def attendance_stats_for_month(staff_ids)
    stats = Hash.new { |h, id| h[id] = [] }
    return {} if staff_ids.blank?

    range = @month_on.beginning_of_day..@month_on.end_of_month.end_of_day
    DailyAttendance.joins(:attendance)
                   .where(staff_id: staff_ids)
                   .where(attendances: { date: range })
                   .where.not(check_in: nil)
                   .pluck('daily_attendances.staff_id', 'attendances.date')
                   .each do |staff_id, date|
      stats[staff_id] << date.to_date
    end

    stats.transform_values { |dates| { days: dates.uniq.size } }
  end

  def build_row(staff, calc, attend = nil)
    attend ||= { days: 0 }
    days = attend[:days].to_i
    monthly = staff.staff_salary_or_wage.to_f
    earned = SalaryCalculation.earned_salary_for(monthly: monthly, month_on: @month_on, days: days)
    payable = calc.payable_amount(days: days)
    lunch = calc.lunch_payment.to_f
    overtime = calc.overtime.to_f
    advance = staff.advance_amount.to_f
    gross = payable + lunch + overtime
    {
      staff: staff,
      calc: calc,
      days: days,
      monthly: monthly,
      earned: earned,
      payable: payable,
      lunch: lunch,
      overtime: overtime,
      gross: gross,
      advance: advance,
      balance: gross - advance
    }
  end
end

