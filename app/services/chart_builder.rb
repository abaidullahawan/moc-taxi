class ChartBuilder
  require 'date'

  def initialize(model_name, pos_type, table_name, params)
    @model     = model_name.constantize
    @pos_type  = pos_type
    @table_name = table_name
    @params    = params

    @supports_balance = if @model.respond_to?(:supports_balance_charts?)
                          @model.supports_balance_charts?
                        else
                          true
                        end

    @balance_filter = @supports_balance ? filter_for(:filter_balance) : nil
    @credit_filter  = filter_for(:filter_credit)
    @debit_filter   = filter_for(:filter_debit)
    @all_filter     = filter_for(:filter_all)

    # Preload the data sets (these methods are your existing model helpers)
    @balance_data = @supports_balance ? @model.chart_balance_data_all(@balance_filter) : nil
    @credit_data  = @model.chart_credit_data_all(@credit_filter)
    @debit_data   = @model.chart_debit_data_all(@debit_filter)
    @all_data     = @model.chart_all_data_all(@all_filter)
  end

  # PUBLIC
  def build
    {
      charts: charts,
      charts_data: charts_data
    }
  end

  private

  def base_chart_options
    {
      chart: { height: 100, type: "line", sparkline: { enabled: true } },
      stroke: { width: 2, curve: 'smooth' },
      markers: { size: 0 },
      grid: { padding: { top: 0, bottom: 0, left: 0 } },
      tooltip: {
        fixed: {
            enabled: true,
            position: 'topRight',
            offsetX: 0,
            offsetY: 0,
        },
      },
      responsive: [
        {
          breakPoint: 576,
          options: { chart: { height: 95 }, grid: { padding: { top: 45, bottom: 0, left: 0 } } }
        }
      ]
    }
  end

  def percentage_change(series)
    return "0%" if series.blank? || series.size < 2

    latest     = series[-1].to_f
    previous   = series[-2].to_f
    return "0%" if previous.zero?

    change = ((latest - previous) / previous) * 100
    sign   = change >= 0 ? "+" : ""
    "#{sign}#{format('%.2f', change)}%"
  end

  def change_color(percentage)
    percentage = percentage.first if percentage.is_a?(Array)
    return "text-muted" if percentage.nil?
    percentage.zero? ? "text-muted" : (percentage.positive? ? "text-success" : "text-danger")
  end



  def filter_for(key)
    @params[key].presence || "today"
  end
  

  def humanize_number(num)
    num = num.to_f
    return "0.0K" if num.zero?

    case num.abs
    when 0...1_000
      num.to_i.to_s
    when 1_000...1_000_000
      "#{(num / 1_000.0).round(1)}K"
    when 1_000_000...1_000_000_000
      "#{(num / 1_000_000.0).round(1)}M"
    when 1_000_000_000...1_000_000_000_000
      "#{(num / 1_000_000_000.0).round(1)}B"
    else
      "#{(num / 1_000_000_000_000.0).round(1)}T"
    end
  end


  def charts
    cards = [
      {
        title: "Credits",
        subtitle: "Total credits recorded",
        price: humanize_number(@credit_data[:totals][:credits]),
        change: @credit_data[:change_percentage],
        change_color: change_color(@credit_data[:change_percentage]),
        chart_ref: "credits",
        options: chart_filter_links(:filter_credit)
      },
      {
        title: "Debits",
        subtitle: "Total debits recorded",
        price: humanize_number(@debit_data[:totals][:debits]),
        change: percentage_change(@debit_data[:debits]),
        change_color: change_color(@debit_data[:debits]),
        chart_ref: "debits",
        options: chart_filter_links(:filter_debit)
      }
    ]

    if @supports_balance
      cards << {
        title: "Total Balance",
        subtitle: "Sum of all account balances",
        price: humanize_number(@balance_data[:totals][:balances]),
        change: percentage_change(@balance_data[:balances]),
        change_color: change_color(@balance_data[:balances]),
        chart_ref: "balance",
        options: chart_filter_links(:filter_balance)
      }
    end

    cards << {
      title: "All Records",
      subtitle: "All record with C/D#{'/B' if @supports_balance}",
      price: all_records_price,
      change: '',
      change_color: change_color(@all_data[:balances]),
      chart_ref: "jama",
      options: chart_filter_links(:filter_all)
    }

    cards
  end



  def charts_data
    data = []

    if @supports_balance
      data << {
        ref: "balance",
        options: base_chart_options.merge({
          series: [{ name: "Balance", data: @balance_data[:balances] }],
          xaxis: { categories: @balance_data[:dates] },
          colors: ["#00ab55"]
        })
      }
    end

    data << {
      ref: "credits",
      options: base_chart_options.merge({
        series: [{ name: "Credit", data: @credit_data[:credits] }],
        xaxis: { categories: @credit_data[:dates] },
        colors: ["#e7515a"]
      })
    }

    data << {
      ref: "debits",
      options: base_chart_options.merge({
        series: [{ name: "Debit", data: @debit_data[:debits] }],
        xaxis: { categories: @debit_data[:dates] },
        colors: ["#00ab55"]
      })
    }

    data << {
      ref: "jama",
      options: base_chart_options.merge({
        series: all_series_data,
        xaxis: { categories: @all_data[:dates] },
        colors: all_series_colors
      })
    }

    data
  end

  def chart_filter_links(filter_key)
    base_params = @params.to_unsafe_h.symbolize_keys.except(:controller, :action)
    current_filter = @params[filter_key].presence || "today"

    %w[today yesterday this_week this_month this_year full_cycle].map do |period|
      {
        title: period.tr("_", " ").capitalize,
        remote: true,
        link: Rails.application.routes.url_helpers.public_send(
          "v2_#{@pos_type}_records_path",
          base_params.merge(filter_key => period)
        ),
        active: (period == current_filter)
      }
    end
  end

  def all_records_price
    price = "C: #{humanize_number(@all_data[:totals][:credits])} | " \
            "D: #{humanize_number(@all_data[:totals][:debits])}"
    price += " | B: #{humanize_number(@all_data[:totals][:balances])}" if @supports_balance
    price
  end

  def all_series_data
    series = [
      { name: "Credit", data: @all_data[:credits] },
      { name: "Debit", data: @all_data[:debits] }
    ]
    series << { name: "Balance", data: @all_data[:balances] } if @supports_balance
    series
  end

  def all_series_colors
    colors = ["#e7515a", "#00ab55"]
    colors << "#465fff" if @supports_balance
    colors
  end
end
