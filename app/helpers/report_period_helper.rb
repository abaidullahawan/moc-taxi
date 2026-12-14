# frozen_string_literal: true

# The dates a list report covers, as its head prints them
# (v2/zerobase/purchases/partials/_report_head): "01 Oct 2026 – 30 Oct 2026",
# "From 01 Oct 2026", "Up to 30 Oct 2026", or "All dates" when the search set
# neither. Takes what the search sent (strings) or dates.
module ReportPeriodHelper
  def report_period(from, to)
    from = report_period_date(from)
    to   = report_period_date(to)
    if from && to then "#{from} – #{to}"
    elsif from then "From #{from}"
    elsif to then "Up to #{to}"
    else 'All dates'
    end
  end

  private

  def report_period_date(value)
    value.presence&.to_date&.strftime('%d %b %Y')
  rescue ArgumentError, NoMethodError
    nil
  end
end
