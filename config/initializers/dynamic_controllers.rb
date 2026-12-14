# config/initializers/dynamic_controllers.rb
# This initializer sets up dynamic controllers for the V2 API.
#
# It iterates over a list of module names, creates a new class for each
# module, and defines a constant for each module.
#
# The new class is a copy of V2::Zerobase::CityController, and is used
# to provide a common API for all the modules.
#
begin
  Rails.application.config.to_prepare do
    modules = %w[housingscheme pos batamega batha industry mobileshop fastfood draw customclear factory coldstorage dealer saleman tower taxi phoneshop oilstation]

    modules.each do |mod|
      mod_camel = mod.camelize

      # const_defined?(..., false): without it the lookup also searches Object
      # and finds the legacy top-level namespaces (::Taxi, ::Batha ...), so the
      # controllers below would be set on those instead of V2::<Type>.
      klass = Class.new(V2::Zerobase::CitiesController) do
        prepend_view_path Rails.root.join("app/views/zerobase/cities")
      end
      mod_module = V2.const_defined?(mod_camel, false) ? V2.const_get(mod_camel, false) : V2.const_set(mod_camel, Module.new)
      mod_module.const_set("CitiesController", klass)

      klass = Class.new(V2::Zerobase::CsvTemplatesController) do
        prepend_view_path Rails.root.join("app/views/zerobase/csv_templates")
      end
      mod_module = V2.const_defined?(mod_camel, false) ? V2.const_get(mod_camel, false) : V2.const_set(mod_camel, Module.new)
      mod_module.const_set("CsvTemplatesController", klass)

      klass = Class.new(V2::Zerobase::ReportsController) do
        prepend_view_path Rails.root.join("app/views/zerobase/reports")
      end
      mod_module = V2.const_defined?(mod_camel, false) ? V2.const_get(mod_camel, false) : V2.const_set(mod_camel, Module.new)
      mod_module.const_set("ReportsController", klass)

      klass = Class.new(V2::Zerobase::PdfTemplatesController) do
        prepend_view_path Rails.root.join("app/views/zerobase/pdf_templates")
      end
      mod_module = V2.const_defined?(mod_camel, false) ? V2.const_get(mod_camel, false) : V2.const_set(mod_camel, Module.new)
      mod_module.const_set("PdfTemplatesController", klass)

      klass = Class.new(V2::Zerobase::AccountsController) do
        prepend_view_path Rails.root.join("app/views/zerobase/accounts")
      end
      mod_module = V2.const_defined?(mod_camel, false) ? V2.const_get(mod_camel, false) : V2.const_set(mod_camel, Module.new)
      mod_module.const_set("AccountsController", klass)

      logsklass = Class.new(V2::Zerobase::LogsController) do
        prepend_view_path Rails.root.join("app/views/zerobase/logs")
      end
      mod_module = V2.const_defined?(mod_camel, false) ? V2.const_get(mod_camel, false) : V2.const_set(mod_camel, Module.new)
      mod_module.const_set("LogsController", logsklass)

      logsklass = Class.new(V2::Zerobase::AnalyticsController) do
        prepend_view_path Rails.root.join("app/views/zerobase/analytics")
      end
      mod_module = V2.const_defined?(mod_camel, false) ? V2.const_get(mod_camel, false) : V2.const_set(mod_camel, Module.new)
      mod_module.const_set("AnalyticsController", logsklass)

      logsklass = Class.new(V2::Zerobase::KeeprAccountsController) do
        prepend_view_path Rails.root.join("app/views/zerobase/keepr_accounts")
      end
      mod_module = V2.const_defined?(mod_camel, false) ? V2.const_get(mod_camel, false) : V2.const_set(mod_camel, Module.new)
      mod_module.const_set("KeeprAccountsController", logsklass)

      logsklass = Class.new(V2::Zerobase::KeeprJournalsController) do
        prepend_view_path Rails.root.join("app/views/zerobase/keepr_journals")
      end
      mod_module = V2.const_defined?(mod_camel, false) ? V2.const_get(mod_camel, false) : V2.const_set(mod_camel, Module.new)
      mod_module.const_set("KeeprJournalsController", logsklass)

      logsklass = Class.new(V2::Zerobase::CountriesController) do
        prepend_view_path Rails.root.join("app/views/zerobase/countries")
      end
      mod_module = V2.const_defined?(mod_camel, false) ? V2.const_get(mod_camel, false) : V2.const_set(mod_camel, Module.new)
      mod_module.const_set("CountriesController", logsklass)
      
      logsklass = Class.new(V2::Zerobase::DepartmentsController) do
        prepend_view_path Rails.root.join("app/views/zerobase/departments")
      end
      mod_module = V2.const_defined?(mod_camel, false) ? V2.const_get(mod_camel, false) : V2.const_set(mod_camel, Module.new)
      mod_module.const_set("DepartmentsController", logsklass)

      logsklass = Class.new(V2::Zerobase::RecordsController) do
        prepend_view_path Rails.root.join("app/views/zerobase/records")
      end
      mod_module = V2.const_defined?(mod_camel, false) ? V2.const_get(mod_camel, false) : V2.const_set(mod_camel, Module.new)
      mod_module.const_set("RecordsController", logsklass)
      
      klass = Class.new(V2::Zerobase::PdfTemplateElementsController) do
        prepend_view_path Rails.root.join("app/views/zerobase/pdf_template_elements")
      end
      mod_module = V2.const_defined?(mod_camel, false) ? V2.const_get(mod_camel, false) : V2.const_set(mod_camel, Module.new)
      mod_module.const_set("PdfTemplateElementsController", klass)
      
      klass = Class.new(V2::Zerobase::UsersController) do
        prepend_view_path Rails.root.join("app/views/zerobase/users")
      end
      mod_module = V2.const_defined?(mod_camel, false) ? V2.const_get(mod_camel, false) : V2.const_set(mod_camel, Module.new)
      mod_module.const_set("UsersController", klass)

      klass = Class.new(V2::Zerobase::UserTypesController) do
        prepend_view_path Rails.root.join("app/views/zerobase/user_types")
      end
      mod_module = V2.const_defined?(mod_camel, false) ? V2.const_get(mod_camel, false) : V2.const_set(mod_camel, Module.new)
      mod_module.const_set("UserTypesController", klass)

      klass = Class.new(V2::Zerobase::SysUsersController) do
        prepend_view_path Rails.root.join("app/views/zerobase/sys_users")
      end
      mod_module = V2.const_defined?(mod_camel, false) ? V2.const_get(mod_camel, false) : V2.const_set(mod_camel, Module.new)
      mod_module.const_set("SysUsersController", klass)

      klass = Class.new(V2::Zerobase::AccountTypesController) do
        prepend_view_path Rails.root.join("app/views/zerobase/account_types")
      end
      mod_module = V2.const_defined?(mod_camel, false) ? V2.const_get(mod_camel, false) : V2.const_set(mod_camel, Module.new)
      mod_module.const_set("AccountTypesController", klass)

      klass = Class.new(V2::Zerobase::ItemTypesController) do
        prepend_view_path Rails.root.join("app/views/zerobase/item_types")
      end
      mod_module = V2.const_defined?(mod_camel, false) ? V2.const_get(mod_camel, false) : V2.const_set(mod_camel, Module.new)
      mod_module.const_set("ItemTypesController", klass)

      klass = Class.new(V2::Zerobase::ProductCategoriesController) do
        prepend_view_path Rails.root.join("app/views/zerobase/product_categories")
      end
      mod_module = V2.const_defined?(mod_camel, false) ? V2.const_get(mod_camel, false) : V2.const_set(mod_camel, Module.new)
      mod_module.const_set("ProductCategoriesController", klass)

      klass = Class.new(V2::Zerobase::ProductSubCategoriesController) do
        prepend_view_path Rails.root.join("app/views/zerobase/product_sub_categories")
      end
      mod_module = V2.const_defined?(mod_camel, false) ? V2.const_get(mod_camel, false) : V2.const_set(mod_camel, Module.new)
      mod_module.const_set("ProductSubCategoriesController", klass)
      
      klass = Class.new(V2::Zerobase::UserGroupsController) do
        prepend_view_path Rails.root.join("app/views/zerobase/user_groups")
      end
      mod_module = V2.const_defined?(mod_camel, false) ? V2.const_get(mod_camel, false) : V2.const_set(mod_camel, Module.new)
      mod_module.const_set("UserGroupsController", klass)

      klass = Class.new(V2::Zerobase::ProductsController) do
        prepend_view_path Rails.root.join("app/views/zerobase/products")
      end
      mod_module = V2.const_defined?(mod_camel, false) ? V2.const_get(mod_camel, false) : V2.const_set(mod_camel, Module.new)
      mod_module.const_set("ProductsController", klass)

      klass = Class.new(V2::Zerobase::ItemsController) do
        prepend_view_path Rails.root.join("app/views/zerobase/items")
      end
      mod_module = V2.const_defined?(mod_camel, false) ? V2.const_get(mod_camel, false) : V2.const_set(mod_camel, Module.new)
      mod_module.const_set("ItemsController", klass)
      
      klass = Class.new(V2::Zerobase::StaffsController) do
        prepend_view_path Rails.root.join("app/views/zerobase/staffs")
      end
      mod_module = V2.const_defined?(mod_camel, false) ? V2.const_get(mod_camel, false) : V2.const_set(mod_camel, Module.new)
      mod_module.const_set("StaffsController", klass)

      klass = Class.new(V2::Zerobase::ProductStocksController) do
        prepend_view_path Rails.root.join("app/views/zerobase/product_stocks")
      end
      mod_module = V2.const_defined?(mod_camel, false) ? V2.const_get(mod_camel, false) : V2.const_set(mod_camel, Module.new)
      mod_module.const_set("ProductStocksController", klass)

      klass = Class.new(V2::Zerobase::PaymentsController) do
        prepend_view_path Rails.root.join("app/views/zerobase/payments")
      end
      mod_module = V2.const_defined?(mod_camel, false) ? V2.const_get(mod_camel, false) : V2.const_set(mod_camel, Module.new)
      mod_module.const_set("PaymentsController", klass)

      klass = Class.new(V2::Zerobase::ExpenseTypesController) do
        prepend_view_path Rails.root.join("app/views/zerobase/expense_types")
      end
      mod_module = V2.const_defined?(mod_camel, false) ? V2.const_get(mod_camel, false) : V2.const_set(mod_camel, Module.new)
      mod_module.const_set("ExpenseTypesController", klass)

      klass = Class.new(V2::Zerobase::ExpenseVouchersController) do
        prepend_view_path Rails.root.join("app/views/zerobase/expense_vouchers")
      end
      mod_module = V2.const_defined?(mod_camel, false) ? V2.const_get(mod_camel, false) : V2.const_set(mod_camel, Module.new)
      mod_module.const_set("ExpenseVouchersController", klass)

      klass = Class.new(V2::Zerobase::ExpensesController) do
        prepend_view_path Rails.root.join("app/views/zerobase/expenses")
      end
      mod_module = V2.const_defined?(mod_camel, false) ? V2.const_get(mod_camel, false) : V2.const_set(mod_camel, Module.new)
      mod_module.const_set("ExpensesController", klass)

      klass = Class.new(V2::Zerobase::LedgerBooksController) do
        prepend_view_path Rails.root.join("app/views/zerobase/ledger_books")
      end
      mod_module = V2.const_defined?(mod_camel, false) ? V2.const_get(mod_camel, false) : V2.const_set(mod_camel, Module.new)
      mod_module.const_set("LedgerBooksController", klass)

      klass = Class.new(V2::Zerobase::StaffLedgerBooksController) do
        prepend_view_path Rails.root.join("app/views/zerobase/staff_ledger_books")
      end
      mod_module = V2.const_defined?(mod_camel, false) ? V2.const_get(mod_camel, false) : V2.const_set(mod_camel, Module.new)
      mod_module.const_set("StaffLedgerBooksController", klass)
      klass = Class.new(V2::Zerobase::DealTypesController) do
        prepend_view_path Rails.root.join("app/views/zerobase/deal_types")
      end
      mod_module = V2.const_defined?(mod_camel, false) ? V2.const_get(mod_camel, false) : V2.const_set(mod_camel, Module.new)
      mod_module.const_set("DealTypesController", klass)

      klass = Class.new(V2::Zerobase::TaskTypesController) do
        prepend_view_path Rails.root.join("app/views/zerobase/task_types")
      end
      mod_module = V2.const_defined?(mod_camel, false) ? V2.const_get(mod_camel, false) : V2.const_set(mod_camel, Module.new)
      mod_module.const_set("TaskTypesController", klass)

      klass = Class.new(V2::Zerobase::LeadStatusesController) do
        prepend_view_path Rails.root.join("app/views/zerobase/lead_statuses")
      end
      mod_module = V2.const_defined?(mod_camel, false) ? V2.const_get(mod_camel, false) : V2.const_set(mod_camel, Module.new)
      mod_module.const_set("LeadStatusesController", klass)

      klass = Class.new(V2::Zerobase::LeadSourcesController) do
        prepend_view_path Rails.root.join("app/views/zerobase/lead_sources")
      end
      mod_module = V2.const_defined?(mod_camel, false) ? V2.const_get(mod_camel, false) : V2.const_set(mod_camel, Module.new)
      mod_module.const_set("LeadSourcesController", klass)

      klass = Class.new(V2::Zerobase::LeadProjectsController) do
        prepend_view_path Rails.root.join("app/views/zerobase/lead_projects")
      end
      mod_module = V2.const_defined?(mod_camel, false) ? V2.const_get(mod_camel, false) : V2.const_set(mod_camel, Module.new)
      mod_module.const_set("LeadProjectsController", klass)

      klass = Class.new(V2::Zerobase::LeadsController) do
        prepend_view_path Rails.root.join("app/views/zerobase/leads")
      end
      mod_module = V2.const_defined?(mod_camel, false) ? V2.const_get(mod_camel, false) : V2.const_set(mod_camel, Module.new)
      mod_module.const_set("LeadsController", klass)

      klass = Class.new(V2::Zerobase::ClientStatusesController) do
        prepend_view_path Rails.root.join("app/views/zerobase/client_statuses")
      end
      mod_module = V2.const_defined?(mod_camel, false) ? V2.const_get(mod_camel, false) : V2.const_set(mod_camel, Module.new)
      mod_module.const_set("ClientStatusesController", klass)

      klass = Class.new(V2::Zerobase::FollowUpsController) do
        prepend_view_path Rails.root.join("app/views/zerobase/follow_ups")
      end
      mod_module = V2.const_defined?(mod_camel, false) ? V2.const_get(mod_camel, false) : V2.const_set(mod_camel, Module.new)
      mod_module.const_set("FollowUpsController", klass)

      klass = Class.new(V2::Zerobase::NotesController) do
        prepend_view_path Rails.root.join("app/views/zerobase/notes")
      end
      mod_module = V2.const_defined?(mod_camel, false) ? V2.const_get(mod_camel, false) : V2.const_set(mod_camel, Module.new)
      mod_module.const_set("NotesController", klass)

      klass = Class.new(V2::Zerobase::TeamMembersController) do
        prepend_view_path Rails.root.join("app/views/zerobase/team_members")
      end
      mod_module = V2.const_defined?(mod_camel, false) ? V2.const_get(mod_camel, false) : V2.const_set(mod_camel, Module.new)
      mod_module.const_set("TeamMembersController", klass)

      klass = Class.new(V2::Zerobase::ContractsController) do
        prepend_view_path Rails.root.join("app/views/v2/zerobase/contracts")
      end
      mod_module.const_set("ContractsController", klass)

      klass = Class.new(V2::Zerobase::ContractTypesController) do
        prepend_view_path Rails.root.join("app/views/v2/zerobase/contract_types")
      end
      mod_module.const_set("ContractTypesController", klass)

      klass = Class.new(V2::Zerobase::SalesController) do
        prepend_view_path Rails.root.join("app/views/v2/zerobase/sales")
      end
      mod_module.const_set("SalesController", klass)

      klass = Class.new(V2::Zerobase::PurchaseSummariesController) do
        prepend_view_path Rails.root.join("app/views/v2/zerobase/purchase_summaries")
      end
      mod_module.const_set("PurchaseSummariesController", klass)

      klass = Class.new(V2::Zerobase::ProductSummariesController) do
        prepend_view_path Rails.root.join("app/views/v2/zerobase/product_summaries")
      end
      mod_module.const_set("ProductSummariesController", klass)

      klass = Class.new(V2::Zerobase::ExpenseSummariesController) do
        prepend_view_path Rails.root.join("app/views/v2/zerobase/expense_summaries")
      end
      mod_module.const_set("ExpenseSummariesController", klass)

      klass = Class.new(V2::Zerobase::AccountsSummariesController) do
        prepend_view_path Rails.root.join("app/views/v2/zerobase/accounts_summaries")
      end
      mod_module.const_set("AccountsSummariesController", klass)

      klass = Class.new(V2::Zerobase::ContractSummariesController) do
        prepend_view_path Rails.root.join("app/views/v2/zerobase/contract_summaries")
      end
      mod_module.const_set("ContractSummariesController", klass)

      klass = Class.new(V2::Zerobase::StaffSummariesController) do
        prepend_view_path Rails.root.join("app/views/v2/zerobase/staff_summaries")
      end
      mod_module.const_set("StaffSummariesController", klass)

      klass = Class.new(V2::Zerobase::UserSummariesController) do
        prepend_view_path Rails.root.join("app/views/v2/zerobase/user_summaries")
      end
      mod_module.const_set("UserSummariesController", klass)

      klass = Class.new(V2::Zerobase::CrmSummaryController) do
        prepend_view_path Rails.root.join("app/views/v2/zerobase/crm_summary")
      end
      mod_module.const_set("CrmSummaryController", klass)

      klass = Class.new(V2::Zerobase::CallLogsController) do
        prepend_view_path Rails.root.join("app/views/v2/zerobase/call_logs")
      end
      mod_module.const_set("CallLogsController", klass)

      # Cold-storage inward/outward. Templates live under
      # app/views/v2/coldstorage/<table>/ and are found through the controller
      # ancestry, so only the ColdStorage system type renders them -- the other
      # types get the routes but never link to them.
      %w[OrderInwards OrderOutwards ColdStorageInwards ColdStorageOutwards].each do |document|
        klass = Class.new(V2::Zerobase.const_get("#{document}Controller"))
        mod_module.const_set("#{document}Controller", klass)
      end

      # The invoice, return and Damage / Settlement screens. V2::Pos holds the
      # only implementation, so the rules for saving, editing, archiving and
      # restoring a voucher (stock, ledger, bill accounts, serials) are one set
      # of code for every business type.
      #
      # The screens are shared too: every type renders the Pos views (the
      # converted Tailwind screens moc-pos serves), as moc-pos does. No type
      # has an app/views/v2/<type>/<document> copy any more. Do not add one:
      # the view path below puts it first, so it would shadow the converted
      # screens for that type with the old Bootstrap ones. The last per-type
      # copies (kiln, plot, taxi and tower forms) were removed on 2026-11-06.
      #
      # Sales invoices have no v2/pos view directory: V2::Pos::SalesInvoices
      # inherits the zerobase controller and its views come from _prefixes.
      voucher_extras = {
        "Taxi" => %w[SalesInvoices SaleReturns].to_h { |d| [d, [TaxiVoucherExtras]] },
        "Tower" => %w[SalesInvoices SaleReturns].to_h { |d| [d, [TowerVoucherExtras]] }
      }
      %w[Purchases SalesInvoices SaleReturns PurchaseReturns SaleSettlements PurchaseSettlements].each do |document|
        next if mod_camel == "Pos" # the real one; do not shadow it

        views = [Rails.root.join("app/views/v2/#{mod}/#{document.underscore}"),
                 Rails.root.join("app/views/v2/pos/#{document.underscore}")].find(&:exist?)
        klass = Class.new(V2::Pos.const_get("#{document}Controller")) do
          prepend_view_path views if views
          include VerticalVoucherFields unless document.end_with?("Settlements")
          voucher_extras.dig(mod_camel, document)&.each { |extra| include extra }
        end
        mod_module.const_set("#{document}Controller", klass)
      end

      klass = Class.new(V2::Zerobase::PoolsController) do
        prepend_view_path Rails.root.join("app/views/v2/zerobase/pools")
      end
      mod_module.const_set("PoolsController", klass)

      klass = Class.new(V2::Zerobase::ComplaintsController) do
        prepend_view_path Rails.root.join("app/views/v2/zerobase/complaints")
      end
      mod_module.const_set("ComplaintsController", klass)
    end
  end
rescue => e
  Rails.logger.error "❌ Dynamic controller init failed: #{e.class} - #{e.message}"
  Rails.logger.error e.backtrace.join("\n")
  raise e
end