# frozen_string_literal: true

# The period picker shared by the per-person CRM pages (CRM Summary's Team
# Performance tab and User Performance): a preset or a custom from/to in the
# query string, turned into a Date range here so every page reads it the same
# way.
module CrmPeriodFilter
  extend ActiveSupport::Concern

  PERIODS = {
    'this_month'   => 'This month',
    'last_month'   => 'Last month',
    'last_7'       => 'Last 7 days',
    'last_30'      => 'Last 30 days',
    'this_quarter' => 'This quarter',
    'custom'       => 'Custom range'
  }.freeze

  private

  def crm_period_param
    PERIODS.key?(params[:period]) ? params[:period] : 'this_month'
  end

  def team_range(period)
    today = Date.current
    case period
    when 'last_month'   then today.prev_month.all_month
    when 'last_7'       then (today - 6)..today
    when 'last_30'      then (today - 29)..today
    when 'this_quarter' then today.all_quarter
    when 'custom'
      from = parse_date(params[:from]) || today.beginning_of_month
      to   = parse_date(params[:to]) || today
      from, to = to, from if from > to
      # A year is the widest window the trend and the target proration are
      # built for; clamp rather than run every query over all history.
      from = to - 365 if (to - from).to_i > 365
      from..to
    else today.all_month
    end
  end

  def parse_date(value)
    Date.iso8601(value.to_s)
  rescue ArgumentError
    nil
  end
end
