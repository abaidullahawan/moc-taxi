# frozen_string_literal: true

module Restaurant
  # Restaurant reports (Restaurant::Report): the overview and a full report
  # per tab -- sales by day, bills, dishes, waiters, payments, tables,
  # cancelled & removed, staff hours. The period is a query parameter on every
  # one -- ?range=last_7 or ?from=2026-11-01&to=2026-11-07 -- worked out here,
  # and the tabs carry it from one report to the next.
  class ReportsController < BaseController
    BILLS_PER_PAGE = 50

    before_action :set_report

    def show; end
    def sales; end
    def dishes; end
    def waiters; end
    def payments; end
    def tables; end
    def losses; end
    def staff_hours; end

    # ?filter= narrows the bills (Report::BILL_FILTERS); its totals cover
    # every bill it keeps, not only this page's.
    def bills
      @filter = params[:filter].presence_in(Report::BILL_FILTERS)
      @bills = @report.bills(@filter).page(params[:page]).per(BILLS_PER_PAGE)
      @bill_totals = @report.bill_totals(@filter)
    end

    private

    def set_report
      @period = Report::Period.from_params(params)
      @report = Report.new(@period)
    end
  end
end
