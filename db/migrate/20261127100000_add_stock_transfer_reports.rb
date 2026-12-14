# frozen_string_literal: true

# The stock transfers list's three Analytics reports (V2::Concerns::StockTransfers),
# on every tenant at deploy rather than by a manual run of
# db/seed/pos/reports_seed.rb, which has the same rows for new tenants.
#
# A report row names the chart: AnalyticsController calls the method its title
# becomes ("Stock transfers per route" -> stock_transfers_per_route). The list's
# Reports tab lists them too.
#
# A title already there, archived (deleted_at) included, is left alone: a
# tenant that removed one does not get it back, and Report titles are unique.
# Plain SQL, so the step does not depend on the Report model's code.
class AddStockTransferReports < ActiveRecord::Migration[7.1]
  REPORTS = [
    ['Stock transfers per route', 'How many transfers went from each branch to each other branch.'],
    ['Stock transfer quantity per product',
     'The quantity of each product or raw item moved between branches (top 20).'],
    ['Stock transfers per month', 'How many transfers were made each month.']
  ].freeze

  def up
    return unless table_exists?(:reports)

    REPORTS.each do |title, description|
      next if select_value("SELECT 1 FROM reports WHERE title = #{quote(title)} LIMIT 1")

      execute <<~SQL.squish
        INSERT INTO reports (title, description, report_model, created_at, updated_at)
        VALUES (#{quote(title)}, #{quote(description)}, 'stock_transfers', NOW(), NOW())
      SQL
    end
  end

  def down
    return unless table_exists?(:reports)

    titles = REPORTS.map { |title, _| quote(title) }.join(', ')
    execute "DELETE FROM reports WHERE report_model = 'stock_transfers' AND title IN (#{titles})"
  end
end
