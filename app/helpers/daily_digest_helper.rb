# Formatting for the daily summary email and its PDF report (DigestMailer).
module DailyDigestHelper
  DIGEST_NOUNS = {
    leads: 'new lead', sales: 'sale', sale_returns: 'sale return',
    purchases: 'purchase', purchase_returns: 'purchase return', expenses: 'expense'
  }.freeze

  def digest_money(amount)
    "Rs #{number_with_delimiter(amount.to_f.round)}"
  end

  # "8 sales, 2 purchases and 3 expenses were recorded." -- the one line an
  # owner reads before deciding whether to look at the figures.
  def digest_sentence(digest)
    parts = digest.rows.select { |row| row.count.positive? }.map do |row|
      pluralize(number_with_delimiter(row.count), DIGEST_NOUNS.fetch(row.key, row.label.downcase))
    end
    return 'Nothing was recorded on this day.' if parts.empty?

    verb = parts.size == 1 && digest.rows.find { |row| row.count.positive? }.count == 1 ? 'was' : 'were'
    "#{parts.to_sentence(last_word_connector: ' and ')} #{verb} recorded."
  end

  # "+12% on previous day" for money rows, "+3 on previous day" for counts.
  # Nothing when the previous day was empty: a change from zero means nothing.
  def digest_change(row)
    now, before = row.amount.nil? ? [row.count, row.previous_count] : [row.amount, row.previous_amount]
    return if before.nil? || before.zero?
    return 'Same as previous day' if now.round == before.round

    sign = now > before ? '+' : '−'
    change = row.amount.nil? ? number_with_delimiter((now - before).abs) : "#{((now - before).abs * 100.0 / before).round}%"
    "#{sign}#{change} on previous day"
  end

  # "9 of 12 people worked in the CRM: 214 actions, 58 calls and 2 leads
  # moved to Closed." -- the user performance email's opening line.
  def performance_sentence(digest)
    active = digest.active_rows
    return 'Nobody recorded any CRM work on this day.' if active.empty?

    t = digest.totals
    parts = [pluralize(number_with_delimiter(t[:actions].first), 'action')]
    parts << pluralize(number_with_delimiter(t[:calls].first), 'call') if t[:calls].first.positive?
    parts << "#{pluralize(number_with_delimiter(t[:closed].first), 'lead')} moved to Closed" if t[:closed].first.positive?
    people = digest.rows.size == active.size ? pluralize(active.size, 'person', plural: 'people') : "#{active.size} of #{digest.rows.size} people"
    "#{people} worked in the CRM: #{parts.to_sentence(last_word_connector: ' and ')}."
  end

  # [now, before] -> "+3 on previous day"; nothing without a previous figure.
  def performance_change((now, before))
    return if before.nil? || (now.zero? && before.zero?)
    return 'Same as previous day' if now == before

    "#{now > before ? '+' : '−'}#{number_with_delimiter((now - before).abs)} on previous day"
  end

  # API and form leads keep the phone on their Contact; older ones typed it
  # into occupation, which the customer form labels "Contact number".
  def digest_lead_phone(lead)
    lead.contact&.mobile.presence || lead.occupation.presence
  end

  def digest_time(record)
    record.created_at.strftime('%I:%M %p')
  end
end
