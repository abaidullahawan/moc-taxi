# frozen_string_literal: true

# Subscription invoicing — System Operator only.
#
# Every monthly bill (SubscriptionPayment) is an invoice document with its own
# number, issue date and due date. This controller lists invoices across all
# tenants (filterable Paid / Unpaid / Overdue), renders a single invoice as a
# printable page or PDF, and lets the operator flip an invoice between paid and
# unpaid.
class SystemOperator::InvoicesController < ApplicationController
  before_action :require_system_operator
  before_action :set_invoice, only: %i[show mark_paid mark_unpaid]

  # GET /system_operator/invoices
  def index
    filtered = load_and_filter_invoices

    @per      = (params[:limit].presence || 15).to_i
    @invoices = Kaminari.paginate_array(filtered).page(params[:page]).per(@per)
  end

  # GET /system_operator/invoices/bulk.pdf — every invoice matching the current
  # filters (Paid / Unpaid / Overdue / All) in one PDF: a cover summary sheet
  # then one full invoice per page. Not paginated — the whole filtered set.
  def bulk
    @invoices = load_and_filter_invoices

    @bulk_billed    = @invoices.sum { |i| i.amount.to_f }
    @bulk_collected = @invoices.sum { |i| i.amount_paid.to_f }
    @bulk_due       = @invoices.sum(&:balance)
    @bulk_overpaid  = @invoices.sum(&:overpaid_by)

    @bulk_title      = "#{@status.capitalize} Invoices"
    @bulk_scope_note = bulk_scope_note

    if @invoices.empty?
      return redirect_back fallback_location: system_operator_invoices_path,
                           alert: 'No invoices match the current filter — nothing to export.'
    end

    filename = "invoices-#{@status}#{"-#{@scoped_subscription.company_type}" if @scoped_subscription}-#{Date.current.strftime('%Y%m%d')}"

    respond_to do |format|
      format.pdf do
        render pdf: filename,
               template: 'system_operator/invoices/bulk',
               layout: 'invoice_pdf',
               formats: [:html],
               page_size: 'A4',
               margin: { top: 12, bottom: 12, left: 10, right: 10 },
               disposition: params[:download].present? ? 'attachment' : 'inline'
      end
      format.html { render :bulk, layout: 'application' }
    end
  end

  # GET /system_operator/invoices/:id — printable invoice document
  # GET /system_operator/invoices/:id.pdf
  def show
    @subscription = @invoice.subscription
    @owner        = owner_names_by_company_type[@subscription.company_type]

    respond_to do |format|
      format.html { render layout: 'application' }
      format.pdf do
        render pdf: @invoice.invoice_no,
               template: 'system_operator/invoices/show',
               layout: 'invoice_pdf',
               formats: [:html],
               page_size: 'A4',
               margin: { top: 12, bottom: 12, left: 10, right: 10 },
               disposition: 'inline'
      end
    end
  end

  # PATCH /system_operator/invoices/:id/mark_paid — settle the whole balance
  def mark_paid
    if @invoice.balance.positive?
      @invoice.settle!(on: params[:paid_on].presence || Date.current,
                       method: params[:payment_method], reference: params[:reference])
      notice = "Invoice #{@invoice.invoice_no} marked PAID (#{helpers.number_with_delimiter(@invoice.amount_paid)})."
    else
      notice = "Invoice #{@invoice.invoice_no} is already paid."
    end
    redirect_back fallback_location: system_operator_invoices_path, notice: notice
  end

  # PATCH /system_operator/invoices/:id/mark_unpaid — clear all recorded payments
  def mark_unpaid
    @invoice.update!(payments_log: [], amount_paid: 0, paid_on: nil)
    redirect_back fallback_location: system_operator_invoices_path,
                  notice: "Invoice #{@invoice.invoice_no} marked UNPAID. #{helpers.number_with_delimiter(@invoice.balance)} is now due."
  end

  private

  def require_system_operator
    return if current_user&.system_operator? || current_user&.developer?

    redirect_to root_path, alert: 'You are not authorized to manage invoices.'
  end

  def set_invoice
    @invoice = SubscriptionPayment.find(params[:id])
  end

  # Loads every invoice, sets the counters/totals the views show, and applies the
  # status + company + search filters and sorting. Shared by index and bulk so the
  # PDF always contains exactly what the list is showing (minus pagination).
  def load_and_filter_invoices
    @subs_by_id  = Subscription.all.index_by(&:id)
    @owner_names = owner_names_by_company_type

    invoices = SubscriptionPayment.all.to_a.select { |i| @subs_by_id.key?(i.subscription_id) }

    @status        = %w[all paid unpaid partial overdue].include?(params[:status]) ? params[:status] : 'all'
    @all_count     = invoices.size
    @paid_count    = invoices.count(&:paid?)
    @unpaid_count  = invoices.reject(&:paid?).size
    @partial_count = invoices.count(&:partial?)
    @overdue_count = invoices.count(&:overdue?)

    @total_billed    = invoices.sum { |i| i.amount.to_f }
    @total_collected = invoices.sum { |i| i.amount_paid.to_f }
    @total_due       = invoices.sum(&:balance)

    filtered =
      case @status
      when 'paid'    then invoices.select(&:paid?)
      when 'unpaid'  then invoices.reject(&:paid?)
      when 'partial' then invoices.select(&:partial?)
      when 'overdue' then invoices.select(&:overdue?)
      else invoices
      end

    # Optional company filter (arriving from a tenant's own ledger page).
    if params[:subscription_id].present?
      filtered = filtered.select { |i| i.subscription_id.to_s == params[:subscription_id].to_s }
      @scoped_subscription = @subs_by_id[params[:subscription_id].to_i]
    end

    # Date range. An invoice carries three meaningful dates, so the operator
    # chooses which one the range applies to (defaults to the invoice date).
    @date_field = %w[issued due paid].include?(params[:date_field]) ? params[:date_field] : 'issued'
    @from       = parse_date(params[:from])
    @to         = parse_date(params[:to])
    # A backwards range would silently return nothing — swap it instead.
    @from, @to = @to, @from if @from && @to && @from > @to

    if @from || @to
      filtered = filtered.select do |i|
        d = invoice_date_for(i, @date_field)
        d.present? && (@from.nil? || d >= @from) && (@to.nil? || d <= @to)
      end
    end

    @q = params[:q].to_s.strip
    if @q.present?
      ql = @q.downcase
      filtered = filtered.select do |i|
        company = @subs_by_id[i.subscription_id]&.company_type.to_s
        i.invoice_no.downcase.include?(ql) ||
          i.month_label.to_s.downcase.include?(ql) ||
          company.downcase.include?(ql) ||
          @owner_names[company].to_s.downcase.include?(ql)
      end
    end

    @sort = %w[invoice company month amount paid balance status due].include?(params[:sort]) ? params[:sort] : 'invoice'
    @dir  = params[:dir] == 'asc' ? 'asc' : 'desc'
    filtered = filtered.sort_by { |i| invoice_sort_key(i, @sort) }
    filtered = filtered.reverse if @dir == 'desc'
    filtered
  end

  # Which date the range filter compares against. paid_on is stored as a string
  # (the max of the payment log entries), so coerce it rather than assuming Date.
  def invoice_date_for(invoice, field)
    case field
    when 'due'  then invoice.due_date
    when 'paid' then (invoice.paid_on.to_date rescue nil)
    else invoice.invoice_date
    end
  end

  def parse_date(raw)
    return nil if raw.blank?

    Date.parse(raw.to_s.strip)
  rescue ArgumentError, TypeError
    nil
  end

  # "Invoice date" / "Due date" / "Payment date", for labels and the PDF cover.
  def date_field_label(field = @date_field)
    { 'due' => 'due date', 'paid' => 'payment date' }.fetch(field, 'invoice date')
  end

  # Human sentence describing what the bulk PDF covers, for the cover sheet.
  def bulk_scope_note
    scope = case @status
            when 'paid'    then 'All paid invoices'
            when 'unpaid'  then 'All unpaid invoices (including partially paid)'
            when 'partial' then 'All partially paid invoices'
            when 'overdue' then 'All overdue invoices'
            else 'All invoices'
            end
    scope += @scoped_subscription ? " for #{@scoped_subscription.company_type}" : ' across all companies'

    if @from && @to
      scope += " with #{date_field_label} between #{@from.strftime('%d %b %Y')} and #{@to.strftime('%d %b %Y')}"
    elsif @from
      scope += " with #{date_field_label} from #{@from.strftime('%d %b %Y')} onwards"
    elsif @to
      scope += " with #{date_field_label} up to #{@to.strftime('%d %b %Y')}"
    end

    scope += " matching “#{@q}”" if @q.present?
    "#{scope}."
  end

  # company_type => "Owner A, Owner B"
  def owner_names_by_company_type
    @owner_names_by_company_type ||=
      User.where('roles_mask & ? > 0', User.mask_for(:super_admin))
          .where.not(company_type: [nil, ''])
          .group_by(&:company_type)
          .transform_values { |users| users.map(&:name).reject(&:blank?).uniq.join(', ') }
  end

  def invoice_sort_key(inv, key)
    case key
    when 'company' then @subs_by_id[inv.subscription_id]&.company_type.to_s.downcase
    when 'month'   then inv.period || Date.new(1900, 1, 1)
    when 'amount'  then inv.amount.to_f
    when 'paid'    then inv.amount_paid.to_f
    when 'balance' then inv.balance
    when 'status'  then inv.paid? ? 0 : (inv.overdue? ? 2 : 1)
    when 'due'     then inv.due_date || Date.new(9999, 12, 31)
    else inv.invoice_no.to_s
    end
  end
end
