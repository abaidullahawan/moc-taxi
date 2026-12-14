# frozen_string_literal: true

# Cities Controller
class V2::Zerobase::ProductsController < ApplicationController
    include PdfCsvGeneralMethod
    include V2::Pos::CitiesHelper

    before_action :check_access
    before_action :set_per_page_pagination, only: %i[index]
    before_action :set_basic_data
    before_action :set_model_object, only: %i[show edit update destroy apply_buffer]

    require 'tempfile'
    require 'csv'

    # ?tab= of the stock tabs on the index, and the Product scope each lists.
    STOCK_TABS = {
      'stock_ok'   => :stock_matching,
      'mismatch'   => :stock_mismatched,
      'zero_stock' => :zero_stock
    }.freeze

    # Download report's With stock / Without stock (?stock=with|without). With
    # stock lists only products with stock on hand (Product.in_stock); Without
    # stock lists every product and leaves out the stock quantity and what it
    # is worth. The tenant's own csv_templates row for products carries only
    # Reg # / Code / Title / Comment, and its pdf_templates row always prints
    # stock, so these exports own their columns rather than editing each
    # tenant's templates.
    EXPORT_STOCK_OPTIONS = %w[with without].freeze
    EXPORT_BASE_COLUMNS = {
      'id' => 'Reg #', 'code' => 'Code', 'title' => 'Title', 'item_type.title' => 'Item type',
      'product_category.title' => 'Category', 'product_sub_category.title' => 'Sub-category'
    }.freeze
    EXPORT_STOCK_COLUMNS = { 'stock' => 'Stock' }.freeze
    EXPORT_PRICE_COLUMNS = { 'cost' => 'Cost', 'sale' => 'Sale' }.freeze
    EXPORT_STOCK_VALUE_COLUMNS = {
      'stock_cost_value' => 'Stock value (cost)', 'stock_sale_value' => 'Stock value (sale)'
    }.freeze
    EXPORT_TAX_COLUMNS = { 'gst' => 'GST' }.freeze
    EXPORT_PDF_TEMPLATE = Rails.root.join('app/views/v2/zerobase/products/pdf/_index_export.html.erb')

    helper_method :product_listing_tab_url, :product_stock_branch_text, :product_branch_filter_options,
                  :product_branch_filter_value, :product_branch_filter_default?

    # GET /cities
    # GET /cities.json
    def index
        if params[:stats_period].present? && request.xhr?
          return render_product_stats_partial
        end

        @options_for_select = @model_name.constantize.all
        @options_for_archive_select = @model_name.constantize.only_deleted

        # Prepare query with product count using Ransack
        @q = @model_name.constantize
            .ransack(params[:q])
        @deleted = @model_name.constantize.only_deleted.ransack(params[:d], search_key: :d)
        # Default sorting if none provided
        @q.sorts = 'id asc' if @q.sorts.empty? && @q.result.any?
        @deleted.sorts = 'id asc' if @deleted.sorts.empty? && @deleted.result.any?

        # Stock OK / Mismatch / Zero stock narrow the same filtered list.
        # All records leaves out the products at zero stock, which the Zero
        # stock tab lists -- except on a tenant that keeps no stock, where
        # every product reads zero (VoucherIndexHelper::STOCKLESS_SYS_TYPES).
        # Every tab reads the stock of the branches the page reads (a user
        # limited to theirs, or a branch picked in the navbar): All records is
        # what they hold, Zero stock what they do not, and Stock OK / Mismatch
        # -- the company's total checked against its vouchers -- list only the
        # products they hold.
        @stock_tab = params[:tab].presence_in(STOCK_TABS.keys)
        @hides_zero_stock = !VoucherIndexHelper::STOCKLESS_SYS_TYPES.include?(pos_setting_sys_type)
        read_ids = product_read_branch_ids
        @stock_branch_ids = (read_ids if branches_enabled? && !BranchStock.all_branches?(read_ids))
        all_records = @hides_zero_stock ? @q.result.not_zero_stock(@stock_branch_ids) : @q.result
        listing = @stock_tab ? @q.result.public_send(STOCK_TABS[@stock_tab], @stock_branch_ids) : all_records
        @stock_tab_counts = ProductStockMovement.tab_counts(@q.result, @stock_branch_ids)
        # The exports read @sorted_data ahead of @q, so they follow the tab too,
        # All records' leaving out zero stock -- apart from Download report's
        # With / Without stock there, which say what they hold (Without stock
        # is every product, a price list).
        exporting = params[:csv].present? || params[:pdf].present?
        if exporting && (@stock_tab || (@hides_zero_stock && !params[:stock].presence_in(EXPORT_STOCK_OPTIONS)))
          @sorted_data = with_branch_stock(listing)
        end

        # Paginated item types result
        @model_listing = listing.page(params[:page]).per(@custom_pagination)
        @deleted_data = @deleted.result.page(params[:page]).per(@custom_pagination)
        # The In / Out columns, for both tables' rows.
        @stock_movements = ProductStockMovement.breakdown(@model_listing.to_a + @deleted_data.to_a)
        # Stock per branch (two or more branches): each row's figures for its
        # Stock card, and the column narrowed to the branches the page reads.
        if branches_enabled?
          row_ids = (@model_listing.to_a + @deleted_data.to_a).map(&:id)
          @branch_breakdowns = BranchStock.breakdowns(Product, row_ids)
          unless BranchStock.all_branches?(read_ids)
            @branch_scope_stock = BranchStock.quantities(Product, row_ids, read_ids)
          end
        end
        # Serials in stock of the rows tracked by serial, for the Serial
        # column's mark when they are not the stock (a tenant without the
        # serial index has none).
        if WarrantySerials.columns_present.include?('side')
          @serial_in_stock = SerialNumber.in_stock_counts(@model_listing.select(&:with_serial).map(&:id))
        end

        @product = Product.pluck(:id, :title, :code)
        @product_categories = ProductCategory.pluck(:id, :title, :code)
        @product_sub_categories = ProductSubCategory.pluck(:id, :title, :code)
        @item_types = ItemType.pluck(:id, :title, :code)

        # Fetch templates for CSV and PDF
        @csv_templates = CsvTemplate.where(table_name: @table_name)
        @pdf_templates = PdfTemplate.where(table_name: @table_name)

        @reports = Report.where(report_model: @table_name)

        @total_categories_count = Product.joins(:product_category).group("product_categories.title").count
        @total_sub_categories_count = ProductSubCategory.joins(:product_category).group('product_categories.title').count


        @deleted_total=@deleted.result.count
        @model_listing_total=all_records.count
        assign_product_stats_cards

        # Handle downloads and exports
        stock_option = params[:stock].presence_in(EXPORT_STOCK_OPTIONS)
        if stock_option && exporting
          # The columns name the product's type, category and sub-category;
          # loaded with the rows rather than a query per row. Listed by title
          # A to Z (the column's collation ignores case), whatever the list's
          # own sort.
          # From All records that is every product, zero stock included (see
          # @sorted_data above): With stock narrows below. Reading only some
          # branches (a user limited to theirs, or a branch picked in the
          # navbar), Without stock is the products those branches hold, as
          # All records lists them: a branch's staff got the company's whole
          # catalogue.
          base = @sorted_data || (@stock_branch_ids ? all_records : @q.result)
          @sorted_data = with_branch_stock(base)
                         .includes(:item_type, :product_category, :product_sub_category)
                         .reorder(:title, :id)
          @sorted_data = @sorted_data.in_stock(@stock_branch_ids) if stock_option == 'with'
        end
        # The export services fall back to the whole @q list when @sorted_data
        # is empty, so an empty With stock, tab or branch exported every
        # product -- a branch holding nothing gave its staff the company's
        # whole list. With rows ticked it is the ticked ones that must be in
        # it (the services narrow to them), or the file came out empty.
        if exporting && @sorted_data && !ExportSelection.narrow(@sorted_data, params).exists?
          return redirect_back fallback_location: v2_route("v2_#{@pos_setting_sys_type_downcase}_#{@table_name}_path"),
                               alert: empty_export_alert(stock_option)
        end
        download_csv_file(table_name: @table_name, method_name: 'index', controller_name: "#{@table_name}_controller",
                          header: stock_option && export_csv_columns(stock_option == 'with')) if request[:csv].present?
        download_pdf_file(table_name: @table_name, method_name: 'index', controller_name: "#{@table_name}_controller",
                          template: stock_option && export_pdf_template(stock_option == 'with')) if params[:pdf].present?
        send_email_file if params[:email].present?
        export_file if params[:export_data].present?  
        @company_type = super_admin_company_name
        pdf_paths = export_file_paths(:pdf, "#{@table_name}_controller")
        csv_paths = export_file_paths(:csv, "#{@table_name}_controller")

        @all_files = (pdf_paths + csv_paths)
        .sort_by { |path| File.mtime(path) }
        .reverse
        .map { |path| File.basename(path) }

    end



    # GET /cities/1
    # GET /cities/1.json
    # GET /cities/1
    def show
        @versions = PaperTrail::Version
            .where(item_type: @model_name, item_id: @model_object.id)
            .order(created_at: :desc)
            .limit(20)

        user_ids = @versions.pluck(:whodunnit).uniq.compact
        users = User.where(id: user_ids).pluck(:id, :name)
        @user_list = users.to_h

        # The Stock history card (v2/zerobase/shared/_stock_history), its
        # Stock Detail rows' changes included (they are logged against it).
        # From the user's history limit on (HistoryAccess).
        @stock_logs = within_history_rows(@model_object.stock_logs).includes(:source)
            .order(created_at: :desc, id: :desc).limit(20)
    end

    # GET /cities/new
    # ?duplicate_of=:id -- the form filled from that product (Duplicate on the
    # list and the product's page); nothing is saved until Create.
    def new
        @duplicate_source = Product.find_by(id: params[:duplicate_of]) if params[:duplicate_of].present?
        @model_object = @duplicate_source ? duplicate_product(@duplicate_source) : @model_name.constantize.new
        set_form_collections
    end

    # GET /cities/1/edit
    def edit
        # These were built in `new` only, so partials/_form's
        # options_from_collection_for_select calls were handed nil here and the
        # edit page raised before it rendered a field.
        set_form_collections
    end

    # POST /cities
    # POST /cities.json
    def create
        @model_object = @model_name.constantize.new(model_object_params)
        # The form's serial rules (ProductSerialStock): serials for opening stock.
        @model_object.form_edit = true if @model_object.respond_to?(:form_edit=)
        begin
        if (branch_stock = posted_branch_stock)
          create_with_branch_stock(branch_stock)
        else
          @model_object.save!
        end
        respond_to do |format|
            format.html { redirect_to v2_route("v2_#{@pos_setting_sys_type_downcase}_#{@table_name}_url"), notice: "#{@model_name.underscore.humanize} was successfully created." }
            format.json { render :show, status: :created, location: @model_object }
        end
        rescue ActiveRecord::RecordInvalid => e
        respond_to do |format|
            format.js { render :create_error}
            format.html { render_form_with_errors(:new) }
        end
        end
    end

    # PATCH/PUT /cities/1
    # PATCH/PUT /cities/1.json
    def update
        # The form's serial rules (ProductSerialStock): no hand edit of a
        # tracked product's stock; serials when it becomes tracked with stock.
        @model_object.form_edit = true if @model_object.respond_to?(:form_edit=)
        begin
        if (branch_stock = posted_branch_stock)
          update_with_branch_stock(branch_stock)
        else
          @model_object.update!(model_object_params)
        end
        
        respond_to do |format|
            format.html { redirect_to v2_route("v2_#{@pos_setting_sys_type_downcase}_#{@table_name}_url"), notice: "#{@model_name.underscore.humanize} was successfully updated." }
            format.json { render :show, status: :ok, location: @model_object }
        end
        rescue ActiveRecord::RecordInvalid => e
        respond_to do |format|
            format.js { render :update_error}
            format.html { render_form_with_errors(:edit) }
        end
        end
    end

    # DELETE /cities/1
    # DELETE /cities/1.json
    def destroy
        begin
            @model_object.destroy! unless @model_object.deleted?
            respond_to do |format|
                flash.now[:notice] = "#{@model_name.underscore.humanize} was successfully Deleted."
                format.js
                format.html { redirect_to v2_route("v2_#{@pos_setting_sys_type_downcase}_#{@table_name}_url"), notice: "#{@model_name.underscore.humanize} was successfully Deleted." }
                format.json { render :show, status: :ok, location: @model_object }
            end
        rescue ActiveRecord::RecordInvalid => e
            respond_to do |format|
                flash.now[:alert] = @model_object.errors.full_messages.join(", ")
                format.js { render :update_error}
                format.html { redirect_to v2_route("v2_#{@pos_setting_sys_type_downcase}_#{@table_name}_path"), alert: @model_object.errors.full_messages.join(", ") }
            end
        end
    end  

    def restore
        @model_object = @model_name.constantize.only_deleted.find(params[:id])
        @model_object.restore!

        respond_to do |format|
            flash.now[:notice] = "#{@model_name.underscore.humanize} was successfully Restored."
            format.js
            format.html { redirect_to v2_route("v2_#{@pos_setting_sys_type_downcase}_#{@table_name}_url"), notice: "#{@model_name.underscore.humanize} was successfully Restored." }
            format.json { render :show, status: :ok, location: @model_object }
        end
    end

    def really_destroy
        @model_object = @model_name.constantize.only_deleted.find(params[:id])
        @model_object.really_destroy!

        respond_to do |format|
            flash.now[:notice] = "#{@model_name.underscore.humanize} was deleted permanently."
            format.js
            format.html { redirect_to v2_route("v2_#{@pos_setting_sys_type_downcase}_#{@table_name}_url"), notice: "#{@model_name.underscore.humanize} was deleted permanently." }
            format.json { render :show, status: :ok, location: @model_object }
        end
    end

    def apply_buffer
      fallback = product_listing_tab_url('mismatch')
      unless check_can_update(@module_permission)
        return redirect_back fallback_location: fallback, alert: 'You are not authorized to change products.'
      end

      buffer = Float(params[:buffer].to_s.strip, exception: false)
      return redirect_back fallback_location: fallback, alert: 'Enter the buffer as a number.' unless buffer&.finite?

      buffer = buffer.round(4)
      @model_object.update_attribute(:buffer_qty, buffer)
      name = @model_object.code.presence || @model_object.title
      redirect_back fallback_location: fallback, notice: "Buffer #{buffer} saved for #{name}."
    end

    # GET products/title_check?title=…&id=… — the form's live check as the
    # title is typed:
    #   matches   up to TITLE_SUGGESTIONS existing products whose title holds
    #             the text (starting with it first), for the dropdown
    #   exists    a product already has exactly this title. Matches what
    #             validates_uniqueness_of refuses on save: the validator reads
    #             klass.unscoped, so an ARCHIVED product's title is taken too,
    #             and it is reported as such
    #   blocking  false where the company turned the rule off
    #             (product_uniq_ignore), so the form only notes the duplicate
    TITLE_SUGGESTIONS = 8
    def title_check
      title = params[:title].to_s.strip
      return render(json: { exists: false, matches: [] }) if title.empty?

      others = Product.unscoped
      others = others.where.not(id: params[:id]) if params[:id].present?

      escaped = Product.sanitize_sql_like(title)
      matches = others.where(deleted_at: nil).where('products.title LIKE ?', "%#{escaped}%")
                      .order(Arel.sql(Product.sanitize_sql_array(['products.title LIKE ? DESC, products.title', "#{escaped}%"])))
                      .limit(TITLE_SUGGESTIONS).pluck(:title, :code)
                      .map { |t, code| { title: t, code: code } }

      match = others.where(title: title).order(:deleted_at).first
      return render(json: { exists: false, matches: matches }) unless match

      render json: {
        exists: true,
        # Product#unique_field_for_user? is private; this is its rule.
        blocking: PosSetting.last&.extra_settings.try(:[], 'product_uniq_ignore').blank?,
        product: { id: match.id, title: match.title, code: match.code, archived: match.deleted_at.present? },
        matches: matches
      }
    end

    # The index on one of its listing tabs ('search' or a STOCK_TABS key),
    # keeping the filters and per-page choice but starting again at page 1.
    def product_listing_tab_url(tab_key)
      query = request.query_parameters.except('page', 'tab', 'csv', 'pdf', 'email', 'export_data').symbolize_keys
      query[:tab] = tab_key.to_s unless tab_key.to_s == 'search'
      v2_route("v2_#{@pos_setting_sys_type_downcase}_#{@table_name}_path", query)
    end

    # "in Shop 2", or "in your branches" for several: the branches whose stock
    # the list reads (@stock_branch_ids).
    def product_stock_branch_text
      ids = Array(@stock_branch_ids)
      ids.one? ? "in #{Branch.title_for(ids.first)}" : 'in your branches'
    end

    # The filter bar's Branch (?branch_id=, two or more branches): the branch
    # whose stock the list, its tabs, the stock cards and the exports read, for
    # this page only. 'all' is every branch the user may use; without it the
    # page reads the navbar's pick (Current.branch_ids), as before.
    PRODUCT_ALL_BRANCHES = 'all'

    def product_read_branch_ids
      return Current.branch_ids unless branches_enabled?

      value = params[:branch_id].to_s
      return allowed_branch_ids if value == PRODUCT_ALL_BRANCHES

      id = value.presence&.to_i
      id && allowed_branch_ids.include?(id) ? [id] : Current.branch_ids
    end

    # [label, value] pairs for the Branch select: every branch first, then
    # each of the user's.
    def product_branch_filter_options
      [[all_branch_access? ? 'All branches' : 'All my branches', PRODUCT_ALL_BRANCHES]] +
        branch_choices.map { |branch| [branch.title, branch.id.to_s] }
    end

    # The option the list is read for: the one picked here, else the navbar's.
    def product_branch_filter_value
      ids = product_read_branch_ids
      ids.nil? || ids.size != 1 ? PRODUCT_ALL_BRANCHES : ids.first.to_s
    end

    # Whether the select shows what the page reads anyway (no filter of its
    # own), so the filter panel does not count it as one.
    def product_branch_filter_default?
      default = current_branch_choice ? current_branch_choice.to_s : PRODUCT_ALL_BRANCHES
      product_branch_filter_value == default
    end

    private

    # The exports' rows with their stock in the branch picked in the navbar
    # (@stock_branch_ids), read as the stock column itself: the CSV's Stock and
    # stock values and the PDF's stock read it, and a big export's job runs
    # this SQL again (CsvExportService#records_source). Every branch: as is.
    def with_branch_stock(relation)
      return relation unless @stock_branch_ids

      columns = Product.column_names.excluding('stock').map { |name| "#{Product.quoted_table_name}.#{Product.connection.quote_column_name(name)}" }
      relation.reselect(Arel.sql("#{columns.join(', ')}, #{BranchStock.stock_sql(Product, @stock_branch_ids)} AS stock"))
    end

    # The With stock / Without stock CSV columns (see EXPORT_STOCK_OPTIONS).
    def export_csv_columns(with_stock)
      columns = EXPORT_BASE_COLUMNS.dup
      columns.merge!(EXPORT_STOCK_COLUMNS) if with_stock
      columns.merge!(EXPORT_PRICE_COLUMNS)
      columns.merge!(EXPORT_STOCK_VALUE_COLUMNS) if with_stock
      columns.merge(EXPORT_TAX_COLUMNS)
    end

    # Why index refused an export with no rows.
    def empty_export_alert(stock_option)
      reason = if @stock_tab && stock_option != 'with'
                 'are on this tab'
               elsif stock_option == 'without' && !@stock_branch_ids
                 'are on this list'
               else
                 "have stock#{" #{product_stock_branch_text}" if @stock_branch_ids}"
               end
      "#{ExportSelection.ids(params).any? ? 'None of the ticked products' : 'No products'} #{reason}, " \
        'so there is nothing to export.'
    end

    # The With stock / Without stock PDF: one template, told which it is, and
    # the branch it lists when the page reads only some (blank: the company).
    def export_pdf_template(with_stock)
      ids = Array(@stock_branch_ids)
      branch_text = if ids.empty? then ''
                    elsif ids.one? then Branch.title_for(ids.first).to_s
                    else 'Your branches'
                    end
      "<% show_stock = #{with_stock ? 'true' : 'false'}; stock_branch_text = #{branch_text.inspect} %>\n" \
        "#{File.read(EXPORT_PDF_TEMPLATE)}"
    end

    # What Duplicate carries over: the fields partials/_form posts, bar the
    # product's identity (code -- the form proposes the next one -- and title,
    # both unique) and what belongs to this product's own units: stock,
    # serials (warranty_list) and the image.
    DUPLICATE_FIELDS = %w[
      item_type_id product_category_id product_sub_category_id
      acquire_type cost sale currency purchase_factor quantity_type weight_type
      minimum optimal maximum gst vat hst pst qst
      with_serial serial_kind warranty_months
    ].freeze

    def duplicate_product(source)
        copy = Product.new(source.attributes.slice(*DUPLICATE_FIELDS))
        copy.title = "#{source.title} (copy)"
        copy
    end

    # The collections partials/_form's selects are built from.
    def set_form_collections
        @product_categories     = ProductCategory.all
        @product_sub_categories = ProductSubCategory.all
        @raw_products           = RawProduct.all
        @item_types             = ItemType.all
    end

    # A failed save used to redirect to the index with the raw errors ("Code
    # has already been taken"), throwing away everything typed. Re-render the
    # form instead, with the toast saying which product it clashes with.
    # The form's Stock by branch (two or more branches): { branch id => stock }
    # of the branches the user may use; nil without it (the one Stock field).
    def posted_branch_stock
        return unless branches_enabled? && params[:branch_stock].respond_to?(:to_unsafe_h)

        params[:branch_stock].to_unsafe_h.each_with_object({}) do |(id, qty), out|
          next unless allowed_branch_ids.include?(id.to_i) && qty.to_s.strip.present?

          out[id.to_i] = qty.to_f
        end
    end

    # A new product's stock, branch by branch: made with the first branch's
    # (its opening stock, and its opening serials' branch), the others added
    # after. A product tracked by serial takes its opening stock in one branch.
    def create_with_branch_stock(branch_stock)
        held = branch_stock.reject { |_, qty| qty.abs < BranchStock::EPSILON }
        if @model_object.with_serial && held.size > 1
          @model_object.errors.add(:base, 'A product tracked by serial takes its opening stock in one branch; ' \
                                          'transfer it to the others once saved.')
          raise ActiveRecord::RecordInvalid, @model_object
        end

        first_id, first_qty = held.first || [default_branch_id, 0.0]
        Product.transaction do
          @model_object.stock = first_qty
          BranchStock.within(first_id) { @model_object.save! }
          @model_object.form_edit = false
          # Opening stock as much as the first branch's (ProductStockMovement
          # counts the log rows by their note).
          held.drop(1).each { |id, qty| BranchStock.set!(@model_object, id, qty, note: StockLoggable::OPENING_STOCK_NOTE) }
        end
    end

    # The fields, then each branch's stock made what was typed (each change
    # logged in its branch). Not for a product tracked by serial: its stock
    # moves with its invoices only (ProductSerialStock).
    def update_with_branch_stock(branch_stock)
        tracked = @model_object.with_serial
        Product.transaction do
          @model_object.update!(model_object_params.except(:stock))
          next if tracked

          @model_object.form_edit = false
          branch_stock.each { |id, qty| BranchStock.set!(@model_object, id, qty) }
        end
    end

    def render_form_with_errors(template)
        set_form_collections
        flash.now[:alert] = duplicate_product_message.presence ||
                            @model_object.errors.full_messages.join(", ")
        render template, status: :unprocessable_entity
    end

    # The uniqueness validator ignores the paranoia scope, so an archived
    # product blocks its name and code too; say so, or the clash is invisible
    # from the list.
    def duplicate_product_message
        %i[title code].filter_map do |attr|
            next unless @model_object.errors.details[attr].any? { |d| d[:error] == :taken }
            value    = @model_object.public_send(attr)
            existing = Product.with_deleted.where.not(id: @model_object.id).find_by(attr => value)
            label    = attr == :title ? %(named "#{value}") : "with code #{value}"
            "A product #{label} already exists#{' in the archive' if existing&.deleted?}."
        end.join(" ")
    end

    def render_product_stats_partial
      @q = @model_name.constantize.ransack(params[:q])
      assign_product_stats_cards
      render 'product_stats_update'
    end

    # The strip above the products list: four figures for the selected period,
    # then two that describe the catalogue as it stands right now.
    #
    # The period used to filter PRODUCTS by created_at, so the four figures were
    # "products whose row was created in this window, and what they are worth".
    # Any catalogue loaded in one go — a seed, an import, a migration — then gave
    # the same answer for every period, which read as a dead control. The window
    # now applies to the movement those products have seen (their invoice lines),
    # which is the thing a week/month/year question is actually about.
    def assign_product_stats_cards
      @stats_period = params[:stats_period].presence || 'full'
      start_date, end_date = product_stats_period_range(@stats_period)

      # Subquery avoids duplicate sums when ransack adds joins. This follows the
      # filter bar, so narrowing the list narrows the figures with it.
      scoped_products = Product.where(id: @q.result.unscope(:order).select(:id))

      # Every invoice line of these products, one relation per line table.
      movement = lambda do |*types|
        VoucherQuery.lines(*types).map do |lines|
          lines = lines.where(product_id: scoped_products.select(:id))
          lines = lines.where(created_at: start_date.beginning_of_day..end_date.end_of_day) if start_date.present? && end_date.present?
          lines
        end
      end

      # Returns come back off the totals rather than adding to them.
      purchase_value = VoucherQuery.sum(movement.call('Purchase'), :total_cost_price) -
                       VoucherQuery.sum(movement.call('PurchaseReturn'), :total_cost_price)
      sale_value     = VoucherQuery.sum(movement.call('Sale'), :total_sale_price) -
                       VoucherQuery.sum(movement.call('SaleReturn'), :total_sale_price)

      period_hint = product_stats_period_label(@stats_period)

      # The rows' Total cost added up. A SQL SUM(stock * cost) multiplies the
      # float column's binary value (5208.33 is 5208.330078...), so it came
      # out a paisa or two off the list.
      # In the branches the page reads, with two or more.
      read_ids = product_read_branch_ids
      stock_column = read_ids ? Arel.sql(BranchStock.stock_sql(Product, read_ids)) : :stock
      stock_value = scoped_products.pluck(stock_column, :cost).sum { |stock, cost| Product.stock_value(stock, cost) }

      @product_stats_cards = [
        { title: 'Products moved', hint: period_hint, tone: 'accent',
          value: movement.call.flat_map { |lines| lines.distinct.pluck(:product_id) }.uniq.size, icon: 'fa-arrow-right-arrow-left' },
        { title: 'Quantity moved', hint: period_hint, tone: 'teal',
          value: VoucherQuery.sum(movement.call, :quantity).round(2), icon: 'fa-cubes' },
        { title: 'Purchase value', hint: period_hint, tone: 'amber',
          value: purchase_value.round(2), icon: 'fa-money-bill-wave' },
        { title: 'Sale value', hint: period_hint, tone: 'rose',
          value: sale_value.round(2), icon: 'fa-hand-holding-usd' },
        { title: 'Stock on hand', hint: 'Now', tone: 'teal',
          value: scoped_products.sum(stock_column).to_f.round(2), icon: 'fa-warehouse' },
        { title: 'Stock value', hint: 'At cost, now', tone: 'amber',
          value: stock_value.round(2), icon: 'fa-coins' }
      ]
    end

    def product_stats_period_range(period)
      today = Date.current
      case period.to_s
      when 'week'
        [today.beginning_of_week, today]
      when 'month'
        [today.beginning_of_month, today]
      when 'year'
        [today.beginning_of_year, today]
      else
        [nil, nil]
      end
    end

    # What the period-scoped tiles say underneath their label, so a reader can
    # tell them from the two that always describe right now.
    def product_stats_period_label(period)
      case period.to_s
      when 'week'  then 'This week'
      when 'month' then 'This month'
      when 'year'  then 'This year'
      else 'All time'
      end
    end

    # Use callbacks to share common setup or constraints between actions.
    def set_model_object
        # with_deleted: acts_as_paranoid hides soft-deleted rows, so re-issuing a
        # DELETE for a row that is already gone raised RecordNotFound -> 404 ->
        # crm_scaffold.js fell back to a real form POST, whose html redirect stored a
        # session flash that then appeared on the next page load.
        @model_object = @model_name.constantize.with_deleted.find(params[:id])
    end

    def set_basic_data
        @table_name = 'products'
        @object_name = 'product'
        @model_name = 'Product'
    end

    # Never trust parameters from the scary internet, only allow the white list through.
    def model_object_params
        params.require(@object_name).permit(
        :item_type_id,
        :code, :title,
        :product_category_id,
        :product_sub_category_id,
        :acquire_type,
        :purchase_type,
        :product_type,
        :purchase_unit,
        :purchase_factor,
        :cost,
        :sale,
        :minimum,
        :optimal,
        :maximum,
        :currency,
        :stock,
        :size_1,
        :size_2,
        :size_3,
        :size_4,
        :size_5,
        :size_6,
        :size_7,
        :size_8,
        :size_9,
        :size_10,
        :size_11,
        :size_12,
        :size_13,
        :raw_product_id,
        :gst, :vat,
        :hst,
        :pst,
        :qst,
        :with_serial, :serial_kind, :opening_serials,
        :warranty_list, :warranty_months,
        :marla,
        :square_feet,
        :profile_image,
        :quantity_type,
        :weight_type,
        :links_attributes => [
          :id,
          :qrcode,
          :brcode,
          :herf,
          :title,
          :_destroy
        ]
      )
    end

    # def send_email_file
    #     EmailJob.perform_later(@q.result.as_json, 'cities/index.pdf.erb', params[:email_value],
    #                             params[:email_choice], params[:subject], params[:body],
    #                             current_user, "Cities-Total-#{@q.result.count}-#{DateTime.now.strftime('%d-%m-%Y-%H-%M')}")
    #     flash[:notice] = if params[:email_value].present?
    #                         "Email has been sent to #{params[:email_value]}"
    #                     else
    #                         "Email has been sent to #{current_user.email}"
    #                     end
    #     redirect_to cities_path
    # end

    def export_file
        export_data("#{@model_name}")
    end
end