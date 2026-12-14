# frozen_string_literal: true

# The stock transfers list's PDF and CSV templates (Download report, Export
# PDF / CSV, a transfer's PDF and Print page), on every tenant at deploy.
#
# The templates live in the seeds -- db/seed/pos/pdf_templates_seed.rb and
# csv_templates_seed.rb -- as every list's do; only their stock_transfers
# entries are read here (the seeds' `pdf_templates = [...]` / `csv_templates =
# [...]` lists, as pdf_templates:refresh reads them), so this step needs no
# manual seed run.
#
# A tenant that already has a live template for a method keeps it (it may have
# edited it on the Templates tab); one is added only where none is. Later edits
# to the seed reach tenants with bin/rails pdf_templates:refresh TABLE=stock_transfers.
class AddStockTransferTemplates < ActiveRecord::Migration[7.1]
  TABLE = 'stock_transfers'

  # Bare models: the JSON columns are written as PdfTemplate / CsvTemplate
  # write them, without depending on those models' code.
  # pdf_templates, as PdfTemplate writes it.
  class SeedPdfTemplate < ActiveRecord::Base
    self.table_name = 'pdf_templates'
  end

  # csv_templates, as CsvTemplate writes it.
  class SeedCsvTemplate < ActiveRecord::Base
    self.table_name = 'csv_templates'
  end

  SEEDS = [
    [SeedPdfTemplate, 'pdf_templates_seed.rb', 'pdf_templates', %i[title content extra_settings]],
    [SeedCsvTemplate, 'csv_templates_seed.rb', 'csv_templates', %i[title header]]
  ].freeze

  def up
    SEEDS.each do |model, file, list, fields|
      next unless table_exists?(model.table_name)

      model.reset_column_information
      seed_entries(file, list).each do |attrs|
        live = model.where(table_name: TABLE, method_name: attrs[:method_name])
        live = live.where(deleted_at: nil) if model.column_names.include?('deleted_at')
        next if live.exists?

        model.create!(attrs.slice(*fields).merge(table_name: TABLE, method_name: attrs[:method_name]))
      end
    end
  end

  def down
    SEEDS.each do |model, file, list, _fields|
      next unless table_exists?(model.table_name)

      titles = seed_entries(file, list).map { |attrs| attrs[:title] }
      model.where(table_name: TABLE, title: titles).delete_all
    end
  end

  private

  # The seed's list, only this table's entries. Each seed is a script that
  # connects to every tenant itself, so only its list literal is evaluated.
  def seed_entries(file, list)
    source = File.read(Rails.root.join('db/seed/pos', file))
    literal = source[/^  #{list} = (\[.*?^  \])$/m, 1] or raise "No #{list} list in #{file}"
    eval(literal).select { |attrs| attrs[:table_name] == TABLE } # rubocop:disable Security/Eval
  end
end
