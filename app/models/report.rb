class Report < ApplicationRecord
  acts_as_paranoid
  validates_uniqueness_of :title
  validates :title, presence: true
  validates :model_name, presence: true

  has_paper_trail ignore: [:updated_at]

  # The Download report rows the two ledger lists offer, and the only ones they
  # keep (db/seed/pos/reports_seed.rb, bin/rails reports:ledger_sync): every
  # entry under the filters, credit only, debit only, with comments -- oldest
  # first. Earlier seeds added eight "Ledger book — ... (oldest / newest
  # first)" and "Staff ledger — ..." rows to each list; those go.
  LEDGER_REPORTS = {
    'ledger_books' => [
      { title: 'Default Ledger Book Report', description: 'Default report for Ledger Book (all entries matching current filters).', extra_json: { 'variant' => 'all' } },
      { title: 'Ledger Book Report (Credit only)', description: 'Ledger entries with credit greater than zero.', extra_json: { 'variant' => 'credit_only' } },
      { title: 'Ledger Book Report (Debit only)', description: 'Ledger entries with debit greater than zero.', extra_json: { 'variant' => 'debit_only' } },
      { title: 'Ledger Book Report (With comments)', description: 'Ledger entries that have a comment.', extra_json: { 'variant' => 'short_comment' } }
    ],
    'staff_ledger_books' => [
      { title: 'Default Staff Ledger Books Report', description: 'Staff ledger (all entries matching current filters).', extra_json: { 'variant' => 'all' } },
      { title: 'Staff Ledger Book Report (Credit only)', description: 'Staff ledger entries with credit greater than zero.', extra_json: { 'variant' => 'credit_only' } },
      { title: 'Staff Ledger Book Report (Debit only)', description: 'Staff ledger entries with debit greater than zero.', extra_json: { 'variant' => 'debit_only' } },
      { title: 'Staff Ledger Book Report (With comments)', description: 'Staff ledger entries that have a comment.', extra_json: { 'variant' => 'short_comment' } }
    ]
  }.transform_values { |list| list.map(&:freeze).freeze }.freeze

  # The seed's rows for LEDGER_REPORTS, report_model included.
  def self.ledger_report_rows
    LEDGER_REPORTS.flat_map { |model, list| list.map { |attrs| attrs.merge(report_model: model) } }
  end


  # app/models/report.rb
  ransacker :title_report_model do
    Arel.sql("CONCAT(title, ' ', report_model)")
  end
end
