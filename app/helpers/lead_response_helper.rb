# frozen_string_literal: true

# Formatting for CRM Summary > Lead Response and the routing settings page.
module LeadResponseHelper
  # Office seconds -> "45 s", "4 min", "1 h 20 min".
  def lr_duration(seconds)
    return '—' if seconds.nil?

    s = seconds.to_i
    return "#{s} s" if s < 60

    minutes = (s / 60.0).round
    return "#{minutes} min" if minutes < 60

    "#{minutes / 60} h #{minutes % 60} min"
  end

  # Tone of an outcome pill: lr-pill--ok / --bad / --warn / --wait / --muted.
  LR_TONES = {
    'responded' => 'ok', 'timed_out' => 'bad', 'escalated' => 'bad',
    'open' => 'wait', 'reassigned' => 'muted', 'cancelled' => 'muted'
  }.freeze

  def lr_pill(row)
    label = row.outcome_label
    label = 'Responded late' if row.outcome == 'responded' && row.late?
    tone = row.late? ? 'warn' : LR_TONES.fetch(row.outcome, 'muted')
    content_tag(:span, label, class: "lr-pill lr-pill--#{tone}")
  end

  def lr_time(time)
    return '—' if time.nil?

    time = time.in_time_zone
    time.to_date == Date.current ? time.strftime('%-l:%M %p') : time.strftime('%-d %b, %-l:%M %p')
  end

  # "in 6 min" / "4 min overdue" / "tomorrow 9:15 AM" for a waiting deadline.
  def lr_due(due, now = Time.current)
    return 'No deadline' if due.nil?

    mins = ((due - now) / 60).round
    if mins.negative? then "#{-mins} min overdue"
    elsif mins < 120 then "in #{mins} min"
    else lr_time(due)
    end
  end

  def lr_rate(value)
    value.nil? ? '—' : "#{value}%"
  end
end
