ActiveRecord::Base.establish_connection "#{Rails.env}".to_sym
all_db_configs = Rails.configuration.database_configuration.select{|dbs| dbs.include?(Rails.env + '_')}
all_db_configs.each do |db_block, db_config|
  company_name = db_block.split(Rails.env + '_')[1]
  puts "---------------------------------------------"
  puts company_name
  puts "---------------------------------------------"
  all_db_configs = Rails.configuration.database_configuration.select{|dbs| dbs.include?(Rails.env + '_')}
  db_config=all_db_configs[Rails.env+'_'+company_name]
  ActiveRecord::Base.establish_connection "#{Rails.env}_#{company_name}".to_sym
  
  #---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------
  #---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------
  #---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------
  #PDF Header/Footer
  #---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------
  #---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------
  #---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------
  pdf_template_elements = [
    {
      title: "pdf_footer",
      content: <<~HTML
        <div style="color: #777777; width: 100%; height: 30px; text-align: center; font-size: 10px;">
          Invoice was created on a computer and is valid without the signature and seal.
        </div>
      HTML
    },
    {
      title: "pdf_header",
      content: <<~HTML
        <div style="padding: 10px 0; margin-bottom: 20px; border-bottom: 1px solid #AAAAAA; color: #555555;  font-size: 14px;">
          <div style="float: left; margin-top: 8px;">
            <img src="[[image]]" style="height: 70px;">
          </div>
          <div style="float: right; text-align: right;">
            <h2 class="urdu-font" style="font-size: 1.4em; font-weight: normal; margin: 0;"><%= @pos_setting.name%></h2>
            <div class="urdu-font"><%= @pos_setting.address%></div>
            <div><%= @pos_setting.phone%></div>
            <div>
              <a href="mailto:<%= @pos_setting.email_to%>" style="color: #0087C3; text-decoration: none;">
                <%= @pos_setting.email_to%>
              </a>
            </div>
          </div>
          <div style="content: ''; display: table; clear: both;"></div>
        </div>
      HTML
    }
  ]

  pdf_template_elements.each do |attrs|
    record = PdfTemplateElement.find_or_initialize_by(title: attrs[:title])
    record.content = attrs[:content]
    record.save!
  end
  #---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------
  #---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------
  #---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------
  #PDFs
  #---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------
  #---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------
  #---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------

  pdf_templates = [
    {
      title: "cities pdf for index",
      table_name: "cities",
      method_name: "index",
      extra_settings: { header: true, footer: true, page_size: "A4", orientation: "Portrait" }.to_json,
      content: <<~HTML
        <% @time = Time.zone.now %>
                <table style="width:100%; border-collapse:collapse; margin:4px 0 18px 0; border-bottom:1px solid #E5E7EB;">
  <tr>
    <td style="width:34%; vertical-align:middle; padding:10px 12px 12px 10px;"></td>
    <td style="width:32%; vertical-align:middle; text-align:center; padding:10px 8px;">
      <div style="font-size:17px; color:#111827; font-weight:600; letter-spacing:0.2px;">Cities List</div>
    </td>
    <td style="width:34%; vertical-align:middle; text-align:right; padding:10px 4px 12px 8px;">
      <div style="font-size:10px; color:#6B7280;">Date &nbsp;<span style="color:#111827; font-weight:600;"><%= @time.strftime("%d/%b/%Y") %></span></div>
      <div style="font-size:10px; color:#6B7280; margin-top:4px;">Time &nbsp;<span style="color:#111827; font-weight:600;"><%= @time.strftime("%I:%M %p") %></span></div>
    </td>
  </tr>
</table>


        <div>
          <table class="custom-table">
            <thead class="t_bg">
              <tr>
                <th class="text-center">ID</th>
                <th class="text-center">Code</th>
                <th class="text-center">Title</th>
                <th class="text-center">Comment</th>
              </tr>
            </thead>
            <tbody>
              <% data.each_with_index do |it, index| %>
                <tr>
                  <td class="text-center" width="80"><%= it['id'] %></td>
                  <td class="text-center" width="100"><%= it['code'] %></td>
                  <td class="text-center"><%= it['title'] %></td>
                  <td class="text-center"><%= it['comment'] %></td>
                </tr>
              <% end %>
            </tbody>
          </table>

      HTML
    },
    {
      title: "cities pdf for show",
      table_name: "cities",
      method_name: "show",
      extra_settings: { header: true, footer: true, page_size: "A4", orientation: "Portrait" }.to_json,
      content: <<~HTML
        <% @time = Time.zone.now %>
                <table style="width:100%; border-collapse:collapse; margin:4px 0 18px 0; border-bottom:1px solid #E5E7EB;">
  <tr>
    <td style="width:34%; vertical-align:middle; padding:10px 12px 12px 10px;"></td>
    <td style="width:32%; vertical-align:middle; text-align:center; padding:10px 8px;">
      <div style="font-size:17px; color:#111827; font-weight:600; letter-spacing:0.2px;">Cities List</div>
    </td>
    <td style="width:34%; vertical-align:middle; text-align:right; padding:10px 4px 12px 8px;">
      <div style="font-size:10px; color:#6B7280;">Date &nbsp;<span style="color:#111827; font-weight:600;"><%= @time.strftime("%d/%b/%Y") %></span></div>
      <div style="font-size:10px; color:#6B7280; margin-top:4px;">Time &nbsp;<span style="color:#111827; font-weight:600;"><%= @time.strftime("%I:%M %p") %></span></div>
    </td>
  </tr>
</table>


        <div>
          <table class="custom-table">
            <thead class="t_bg">
              <tr>
                <th class="text-center">ID</th>
                <th class="text-center">Code</th>
                <th class="text-center">Title</th>
                <th class="text-center">Comment</th>
              </tr>
            </thead>
            <tbody>
              <% data.each_with_index do |it, index| %>
                <tr>
                  <td class="text-center" width="80"><%= it['id'] %></td>
                  <td class="text-center" width="100"><%= it['code'] %></td>
                  <td class="text-center"><%= it['title'] %></td>
                  <td class="text-center"><%= it['comment'] %></td>
                </tr>
              <% end %>
            </tbody>
          </table>

      HTML
    },
    {
      title: "Expense Types for index",
      table_name: "expense_types",
      method_name: "index",
      extra_settings: { header: true, footer: true, page_size: "A4", orientation: "Portrait" }.to_json,
      content: <<~HTML
        <% @time = Time.zone.now %>
                <table style="width:100%; border-collapse:collapse; margin:4px 0 18px 0; border-bottom:1px solid #E5E7EB;">
  <tr>
    <td style="width:34%; vertical-align:middle; padding:10px 12px 12px 10px;"></td>
    <td style="width:32%; vertical-align:middle; text-align:center; padding:10px 8px;">
      <div style="font-size:17px; color:#111827; font-weight:600; letter-spacing:0.2px;">Expense Types List</div>
    </td>
    <td style="width:34%; vertical-align:middle; text-align:right; padding:10px 4px 12px 8px;">
      <div style="font-size:10px; color:#6B7280;">Date &nbsp;<span style="color:#111827; font-weight:600;"><%= @time.strftime("%d/%b/%Y") %></span></div>
      <div style="font-size:10px; color:#6B7280; margin-top:4px;">Time &nbsp;<span style="color:#111827; font-weight:600;"><%= @time.strftime("%I:%M %p") %></span></div>
    </td>
  </tr>
</table>


        <div>
          <table class="custom-table">
            <thead class="t_bg">
              <tr>
                <th class="text-center">ID</th>
                <th class="text-center">Code</th>
                <th class="text-center">Title</th>
                <th class="text-center">Comment</th>
              </tr>
            </thead>
            <tbody>
              <% data.each_with_index do |it, index| %>
                <tr>
                  <td class="text-center" width="80"><%= it['id'] %></td>
                  <td class="text-center" width="100"><%= it['code'] %></td>
                  <td class="text-center"><%= it['title'] %></td>
                  <td class="text-center"><%= it['comment'] %></td>
                </tr>
              <% end %>
            </tbody>
          </table>

      HTML
    },
    {
      title: "Expense Types for show",
      table_name: "expense_types",
      method_name: "show",
      extra_settings: { header: true, footer: true, page_size: "A4", orientation: "Portrait" }.to_json,
      content: <<~HTML
        <% @time = Time.zone.now %>
                <table style="width:100%; border-collapse:collapse; margin:4px 0 18px 0; border-bottom:1px solid #E5E7EB;">
  <tr>
    <td style="width:34%; vertical-align:middle; padding:10px 12px 12px 10px;"></td>
    <td style="width:32%; vertical-align:middle; text-align:center; padding:10px 8px;">
      <div style="font-size:17px; color:#111827; font-weight:600; letter-spacing:0.2px;">Expense Types List</div>
    </td>
    <td style="width:34%; vertical-align:middle; text-align:right; padding:10px 4px 12px 8px;">
      <div style="font-size:10px; color:#6B7280;">Date &nbsp;<span style="color:#111827; font-weight:600;"><%= @time.strftime("%d/%b/%Y") %></span></div>
      <div style="font-size:10px; color:#6B7280; margin-top:4px;">Time &nbsp;<span style="color:#111827; font-weight:600;"><%= @time.strftime("%I:%M %p") %></span></div>
    </td>
  </tr>
</table>


        <div>
          <table class="custom-table">
            <thead class="t_bg">
              <tr>
                <th class="text-center">ID</th>
                <th class="text-center">Code</th>
                <th class="text-center">Title</th>
                <th class="text-center">Comment</th>
              </tr>
            </thead>
            <tbody>
              <% data.each_with_index do |it, index| %>
                <tr>
                  <td class="text-center" width="80"><%= it['id'] %></td>
                  <td class="text-center" width="100"><%= it['code'] %></td>
                  <td class="text-center"><%= it['title'] %></td>
                  <td class="text-center"><%= it['comment'] %></td>
                </tr>
              <% end %>
            </tbody>
          </table>

      HTML
    },
    {
      title: "departments pdf for index",
      table_name: "departments",
      method_name: "index",
      extra_settings: { header: true, footer: true, page_size: "A4", orientation: "Portrait" }.to_json,
      content: <<~HTML
        <% @time = Time.zone.now %>
                <table style="width:100%; border-collapse:collapse; margin:4px 0 18px 0; border-bottom:1px solid #E5E7EB;">
  <tr>
    <td style="width:34%; vertical-align:middle; padding:10px 12px 12px 10px;"></td>
    <td style="width:32%; vertical-align:middle; text-align:center; padding:10px 8px;">
      <div style="font-size:17px; color:#111827; font-weight:600; letter-spacing:0.2px;">Departments List</div>
    </td>
    <td style="width:34%; vertical-align:middle; text-align:right; padding:10px 4px 12px 8px;">
      <div style="font-size:10px; color:#6B7280;">Date &nbsp;<span style="color:#111827; font-weight:600;"><%= @time.strftime("%d/%b/%Y") %></span></div>
      <div style="font-size:10px; color:#6B7280; margin-top:4px;">Time &nbsp;<span style="color:#111827; font-weight:600;"><%= @time.strftime("%I:%M %p") %></span></div>
    </td>
  </tr>
</table>


        <div>
          <table class="custom-table">
            <thead class="t_bg">
              <tr>
                <th class="text-center">ID</th>
                <th class="text-center">Code</th>
                <th class="text-center">Title</th>
                <th class="text-center">Comment</th>
              </tr>
            </thead>
            <tbody>
              <% data.each_with_index do |it, index| %>
                <tr>
                  <td class="text-center" width="80"><%= it['id'] %></td>
                  <td class="text-center" width="100"><%= it['code'] %></td>
                  <td class="text-center"><%= it['title'] %></td>
                  <td class="text-center"><%= it['comment'] %></td>
                </tr>
              <% end %>
            </tbody>
          </table>

      HTML
    },
    {
      title: "departments pdf for show",
      table_name: "departments",
      method_name: "show",
      extra_settings: { header: true, footer: true, page_size: "A4", orientation: "Portrait" }.to_json,
      content: <<~HTML
        <% @time = Time.zone.now %>
                <table style="width:100%; border-collapse:collapse; margin:4px 0 18px 0; border-bottom:1px solid #E5E7EB;">
  <tr>
    <td style="width:34%; vertical-align:middle; padding:10px 12px 12px 10px;"></td>
    <td style="width:32%; vertical-align:middle; text-align:center; padding:10px 8px;">
      <div style="font-size:17px; color:#111827; font-weight:600; letter-spacing:0.2px;">Departments List</div>
    </td>
    <td style="width:34%; vertical-align:middle; text-align:right; padding:10px 4px 12px 8px;">
      <div style="font-size:10px; color:#6B7280;">Date &nbsp;<span style="color:#111827; font-weight:600;"><%= @time.strftime("%d/%b/%Y") %></span></div>
      <div style="font-size:10px; color:#6B7280; margin-top:4px;">Time &nbsp;<span style="color:#111827; font-weight:600;"><%= @time.strftime("%I:%M %p") %></span></div>
    </td>
  </tr>
</table>


        <div>
          <table class="custom-table">
            <thead class="t_bg">
              <tr>
                <th class="text-center">ID</th>
                <th class="text-center">Code</th>
                <th class="text-center">Title</th>
                <th class="text-center">Comment</th>
              </tr>
            </thead>
            <tbody>
              <% data.each_with_index do |it, index| %>
                <tr>
                  <td class="text-center" width="80"><%= it['id'] %></td>
                  <td class="text-center" width="100"><%= it['code'] %></td>
                  <td class="text-center"><%= it['title'] %></td>
                  <td class="text-center"><%= it['comment'] %></td>
                </tr>
              <% end %>
            </tbody>
          </table>

      HTML
    },
    {
      title: "Product Category pdf for index",
      table_name: "product_categories",
      method_name: "index",
      extra_settings: {
        header: true,
        footer: true,
        page_size: "A4",
        orientation: "Portrait"
      }.to_json,
      content: <<~HTML
        <% @time = Time.zone.now %>
                <table style="width:100%; border-collapse:collapse; margin:4px 0 18px 0; border-bottom:1px solid #E5E7EB;">
  <tr>
    <td style="width:34%; vertical-align:middle; padding:10px 12px 12px 10px;"></td>
    <td style="width:32%; vertical-align:middle; text-align:center; padding:10px 8px;">
      <div style="font-size:17px; color:#111827; font-weight:600; letter-spacing:0.2px;">Product Categories List</div>
    </td>
    <td style="width:34%; vertical-align:middle; text-align:right; padding:10px 4px 12px 8px;">
      <div style="font-size:10px; color:#6B7280;">Date &nbsp;<span style="color:#111827; font-weight:600;"><%= @time.strftime("%d/%b/%Y") %></span></div>
      <div style="font-size:10px; color:#6B7280; margin-top:4px;">Time &nbsp;<span style="color:#111827; font-weight:600;"><%= @time.strftime("%I:%M %p") %></span></div>
    </td>
  </tr>
</table>


        <div>
          <table class="custom-table">
            <thead class="t_bg">
              <tr>
                <th class="text-center">ID</th>
                <th class="text-center">Code</th>
                <th class="text-center">Title</th>
                <th class="text-center">Comment</th>
              </tr>
            </thead>
            <tbody>
              <% data.each_with_index do |it, index| %>
                <tr>
                  <td class="text-center" width="80"><%= it['id'] %></td>
                  <td class="text-center" width="100"><%= it['code'] %></td>
                  <td class="text-center"><%= it['title'] %></td>
                  <td class="text-center"><%= it['comment'] %></td>
                </tr>
              <% end %>
            </tbody>
          </table>

      HTML
    },
    {
      title: "Product Category pdf for show",
      table_name: "product_categories",
      method_name: "show",
      extra_settings: {
        header: true,
        footer: true,
        page_size: "A4",
        orientation: "Portrait"
      }.to_json,
      content: <<~HTML
        <% @time = Time.zone.now %>
                <table style="width:100%; border-collapse:collapse; margin:4px 0 18px 0; border-bottom:1px solid #E5E7EB;">
  <tr>
    <td style="width:34%; vertical-align:middle; padding:10px 12px 12px 10px;"></td>
    <td style="width:32%; vertical-align:middle; text-align:center; padding:10px 8px;">
      <div style="font-size:17px; color:#111827; font-weight:600; letter-spacing:0.2px;">Product Categories List</div>
    </td>
    <td style="width:34%; vertical-align:middle; text-align:right; padding:10px 4px 12px 8px;">
      <div style="font-size:10px; color:#6B7280;">Date &nbsp;<span style="color:#111827; font-weight:600;"><%= @time.strftime("%d/%b/%Y") %></span></div>
      <div style="font-size:10px; color:#6B7280; margin-top:4px;">Time &nbsp;<span style="color:#111827; font-weight:600;"><%= @time.strftime("%I:%M %p") %></span></div>
    </td>
  </tr>
</table>


        <div>
          <table class="custom-table">
            <thead class="t_bg">
              <tr>
                <th class="text-center">ID</th>
                <th class="text-center">Code</th>
                <th class="text-center">Title</th>
                <th class="text-center">Comment</th>
              </tr>
            </thead>
            <tbody>
              <% data.each_with_index do |it, index| %>
                <tr>
                  <td class="text-center" width="80"><%= it['id'] %></td>
                  <td class="text-center" width="100"><%= it['code'] %></td>
                  <td class="text-center"><%= it['title'] %></td>
                  <td class="text-center"><%= it['comment'] %></td>
                </tr>
              <% end %>
            </tbody>
          </table>

      HTML
    },
    {
      title: "Product Sub Category pdf for index",
      table_name: "product_sub_categories",
      method_name: "index",
      extra_settings: {
        header: true,
        footer: true,
        page_size: "A4",
        orientation: "Portrait"
      }.to_json,
      content: <<~HTML
        <% @time = Time.zone.now %>
                <table style="width:100%; border-collapse:collapse; margin:4px 0 18px 0; border-bottom:1px solid #E5E7EB;">
  <tr>
    <td style="width:34%; vertical-align:middle; padding:10px 12px 12px 10px;"></td>
    <td style="width:32%; vertical-align:middle; text-align:center; padding:10px 8px;">
      <div style="font-size:17px; color:#111827; font-weight:600; letter-spacing:0.2px;">Product Sub Categories List</div>
    </td>
    <td style="width:34%; vertical-align:middle; text-align:right; padding:10px 4px 12px 8px;">
      <div style="font-size:10px; color:#6B7280;">Date &nbsp;<span style="color:#111827; font-weight:600;"><%= @time.strftime("%d/%b/%Y") %></span></div>
      <div style="font-size:10px; color:#6B7280; margin-top:4px;">Time &nbsp;<span style="color:#111827; font-weight:600;"><%= @time.strftime("%I:%M %p") %></span></div>
    </td>
  </tr>
</table>


        <div>
          <table class="custom-table">
            <thead class="t_bg">
              <tr>
                <th class="text-center">ID</th>
                <th class="text-center">Code</th>
                <th class="text-center">Title</th>
                <th class="text-center">Product Category</th>
                <th class="text-center">Comment</th>
              </tr>
            </thead>
            <tbody>
              <% data.each_with_index do |it, index| %>
                <tr>
                  <td class="text-center" width="80"><%= it['id'] %></td>
                  <td class="text-center" width="100"><%= it['code'] %></td>
                  <td class="text-center"><%= it['title'] %></td>
                  <td class="text-center"><%= it[:product_category].title %></td>
                  <td class="text-center"><%= it['comment'] %></td>
                </tr>
              <% end %>
            </tbody>
          </table>

      HTML
    },
    {
      title: "Product Sub Category pdf for show",
      table_name: "product_sub_categories",
      method_name: "show",
      extra_settings: {
        header: true,
        footer: true,
        page_size: "A4",
        orientation: "Portrait"
      }.to_json,
      content: <<~HTML
        <% @time = Time.zone.now %>
                <table style="width:100%; border-collapse:collapse; margin:4px 0 18px 0; border-bottom:1px solid #E5E7EB;">
  <tr>
    <td style="width:34%; vertical-align:middle; padding:10px 12px 12px 10px;"></td>
    <td style="width:32%; vertical-align:middle; text-align:center; padding:10px 8px;">
      <div style="font-size:17px; color:#111827; font-weight:600; letter-spacing:0.2px;">Product Sub Categories List</div>
    </td>
    <td style="width:34%; vertical-align:middle; text-align:right; padding:10px 4px 12px 8px;">
      <div style="font-size:10px; color:#6B7280;">Date &nbsp;<span style="color:#111827; font-weight:600;"><%= @time.strftime("%d/%b/%Y") %></span></div>
      <div style="font-size:10px; color:#6B7280; margin-top:4px;">Time &nbsp;<span style="color:#111827; font-weight:600;"><%= @time.strftime("%I:%M %p") %></span></div>
    </td>
  </tr>
</table>


        <div>
          <table class="custom-table">
            <thead class="t_bg">
              <tr>
                <th class="text-center">ID</th>
                <th class="text-center">Code</th>
                <th class="text-center">Title</th>
                <th class="text-center">Product Category</th>
                <th class="text-center">Comment</th>
              </tr>
            </thead>
            <tbody>
              <% data.each_with_index do |it, index| %>
                <tr>
                  <td class="text-center" width="80"><%= it['id'] %></td>
                  <td class="text-center" width="100"><%= it['code'] %></td>
                  <td class="text-center"><%= it['title'] %></td>
                  <td class="text-center"><%= it[:product_category].title %></td>
                  <td class="text-center"><%= it['comment'] %></td>
                </tr>
              <% end %>
            </tbody>
          </table>

      HTML
    },
    {
      title: "pdf templates pdf for index",
      table_name: "pdf_templates",
      method_name: "index",
      extra_settings: {
        header: true,
        footer: true,
        page_size: "A4",
        orientation: "Portrait"
      }.to_json,
      content: <<~HTML
        <% @time = Time.zone.now %>
                <table style="width:100%; border-collapse:collapse; margin:4px 0 18px 0; border-bottom:1px solid #E5E7EB;">
  <tr>
    <td style="width:34%; vertical-align:middle; padding:10px 12px 12px 10px;"></td>
    <td style="width:32%; vertical-align:middle; text-align:center; padding:10px 8px;">
      <div style="font-size:17px; color:#111827; font-weight:600; letter-spacing:0.2px;">Pdf Templates List</div>
    </td>
    <td style="width:34%; vertical-align:middle; text-align:right; padding:10px 4px 12px 8px;">
      <div style="font-size:10px; color:#6B7280;">Date &nbsp;<span style="color:#111827; font-weight:600;"><%= @time.strftime("%d/%b/%Y") %></span></div>
      <div style="font-size:10px; color:#6B7280; margin-top:4px;">Time &nbsp;<span style="color:#111827; font-weight:600;"><%= @time.strftime("%I:%M %p") %></span></div>
    </td>
  </tr>
</table>


        <div>
        <table class="custom-table">

          <thead class="t_bg">
            <tr>
              <th class="text-center">ID</th>
              <th class="text-center">Code</th>
              <th class="text-center">Title</th>
              <th class="text-center">Comment</th>
              <th class="text-center">Method</th>
              <th class="text-center">Table</th>
            </tr>
          </thead>
          <tbody>
            <% data.each_with_index do |it, index| %>
              <tr>
                <td class="text-center" width="80"><%= it['id'] %></td>
                <td class="text-center" width="100"><%= it['code'] %></td>
                <td class="text-center"><%= it['title'] %></td>
                <td class="text-center"><%= it['comment'] %></td>
                <td class="text-center"><%= it['method_name'] %></td>
                <td class="text-center"><%= it['table_name'] %></td>
              </tr>
            <% end %>
          </tbody>
        </table>

        </div>
      HTML
    },
    {
      title: "pdf templates pdf for show",
      table_name: "pdf_templates",
      method_name: "show",
      extra_settings: {
        header: true,
        footer: true,
        page_size: "A4",
        orientation: "Portrait"
      }.to_json,
      content: <<~HTML
        <% @time = Time.zone.now %>
                <table style="width:100%; border-collapse:collapse; margin:4px 0 18px 0; border-bottom:1px solid #E5E7EB;">
  <tr>
    <td style="width:34%; vertical-align:middle; padding:10px 12px 12px 10px;"></td>
    <td style="width:32%; vertical-align:middle; text-align:center; padding:10px 8px;">
      <div style="font-size:17px; color:#111827; font-weight:600; letter-spacing:0.2px;">Pdf Templates List</div>
    </td>
    <td style="width:34%; vertical-align:middle; text-align:right; padding:10px 4px 12px 8px;">
      <div style="font-size:10px; color:#6B7280;">Date &nbsp;<span style="color:#111827; font-weight:600;"><%= @time.strftime("%d/%b/%Y") %></span></div>
      <div style="font-size:10px; color:#6B7280; margin-top:4px;">Time &nbsp;<span style="color:#111827; font-weight:600;"><%= @time.strftime("%I:%M %p") %></span></div>
    </td>
  </tr>
</table>


        <div>
        <table class="custom-table">

          <thead class="t_bg">
            <tr>
              <th class="text-center">ID</th>
              <th class="text-center">Code</th>
              <th class="text-center">Title</th>
              <th class="text-center">Comment</th>
              <th class="text-center">Method</th>
              <th class="text-center">Table</th>
            </tr>
          </thead>
          <tbody>
            <% data.each_with_index do |it, index| %>
              <tr>
                <td class="text-center" width="80"><%= it['id'] %></td>
                <td class="text-center" width="100"><%= it['code'] %></td>
                <td class="text-center"><%= it['title'] %></td>
                <td class="text-center"><%= it['comment'] %></td>
                <td class="text-center"><%= it['method_name'] %></td>
                <td class="text-center"><%= it['table_name'] %></td>
              </tr>
            <% end %>
          </tbody>
        </table>

        </div>
      HTML
    },
    {
      title: "csv template pdf for index",
      table_name: "csv_templates",
      method_name: "index",
      extra_settings: {
        header: true,
        footer: true,
        page_size: "A4",
        orientation: "Portrait"
      }.to_json,
      content: <<~HTML
        <% @time = Time.zone.now %>
                <table style="width:100%; border-collapse:collapse; margin:4px 0 18px 0; border-bottom:1px solid #E5E7EB;">
  <tr>
    <td style="width:34%; vertical-align:middle; padding:10px 12px 12px 10px;"></td>
    <td style="width:32%; vertical-align:middle; text-align:center; padding:10px 8px;">
      <div style="font-size:17px; color:#111827; font-weight:600; letter-spacing:0.2px;">CSV templates List</div>
    </td>
    <td style="width:34%; vertical-align:middle; text-align:right; padding:10px 4px 12px 8px;">
      <div style="font-size:10px; color:#6B7280;">Date &nbsp;<span style="color:#111827; font-weight:600;"><%= @time.strftime("%d/%b/%Y") %></span></div>
      <div style="font-size:10px; color:#6B7280; margin-top:4px;">Time &nbsp;<span style="color:#111827; font-weight:600;"><%= @time.strftime("%I:%M %p") %></span></div>
    </td>
  </tr>
</table>


        <div>
          <table class="custom-table">
            <thead class="t_bg">
              <tr>
                <th class="text-center">ID</th>
                <th class="text-center">Code</th>
                <th class="text-center">Title</th>
                <th class="text-center">Comment</th>
                <th class="text-center">Method</th>
                <th class="text-center">Table</th>
              </tr>
            </thead>
            <tbody>
              <% data.each_with_index do |it, index| %>
                <tr>
                  <td class="text-center" width="80"><%= it['id'] %></td>
                  <td class="text-center" width="100"><%= it['code'] %></td>
                  <td class="text-center"><%= it['title'] %></td>
                  <td class="text-center"><%= it['comment'] %></td>
                  <td class="text-center"><%= it['method_name'] %></td>
                  <td class="text-center"><%= it['table_name'] %></td>
                </tr>
              <% end %>
            </tbody>
          </table>

      HTML
    },
    {
      title: "csv template pdf for show",
      table_name: "csv_templates",
      method_name: "show",
      extra_settings: {
        header: true,
        footer: true,
        page_size: "A4",
        orientation: "Portrait"
      }.to_json,
      content: <<~HTML
        <% @time = Time.zone.now %>
                <table style="width:100%; border-collapse:collapse; margin:4px 0 18px 0; border-bottom:1px solid #E5E7EB;">
  <tr>
    <td style="width:34%; vertical-align:middle; padding:10px 12px 12px 10px;"></td>
    <td style="width:32%; vertical-align:middle; text-align:center; padding:10px 8px;">
      <div style="font-size:17px; color:#111827; font-weight:600; letter-spacing:0.2px;">CSV templates List</div>
    </td>
    <td style="width:34%; vertical-align:middle; text-align:right; padding:10px 4px 12px 8px;">
      <div style="font-size:10px; color:#6B7280;">Date &nbsp;<span style="color:#111827; font-weight:600;"><%= @time.strftime("%d/%b/%Y") %></span></div>
      <div style="font-size:10px; color:#6B7280; margin-top:4px;">Time &nbsp;<span style="color:#111827; font-weight:600;"><%= @time.strftime("%I:%M %p") %></span></div>
    </td>
  </tr>
</table>


        <div>
          <table class="custom-table">
            <thead class="t_bg">
              <tr>
                <th class="text-center">ID</th>
                <th class="text-center">Code</th>
                <th class="text-center">Title</th>
                <th class="text-center">Comment</th>
                <th class="text-center">Method</th>
                <th class="text-center">Table</th>
              </tr>
            </thead>
            <tbody>
              <% data.each_with_index do |it, index| %>
                <tr>
                  <td class="text-center" width="80"><%= it['id'] %></td>
                  <td class="text-center" width="100"><%= it['code'] %></td>
                  <td class="text-center"><%= it['title'] %></td>
                  <td class="text-center"><%= it['comment'] %></td>
                  <td class="text-center"><%= it['method_name'] %></td>
                  <td class="text-center"><%= it['table_name'] %></td>
                </tr>
              <% end %>
            </tbody>
          </table>

      HTML
    },
    {
      title: "Reports PDF for index",
      table_name: "reports",
      method_name: "index",
      extra_settings: {
        header: true,
        footer: true,
        page_size: "A4",
        orientation: "Portrait"
      }.to_json,
      content: <<~HTML
        <% @time = Time.zone.now %>
                <table style="width:100%; border-collapse:collapse; margin:4px 0 18px 0; border-bottom:1px solid #E5E7EB;">
  <tr>
    <td style="width:34%; vertical-align:middle; padding:10px 12px 12px 10px;"></td>
    <td style="width:32%; vertical-align:middle; text-align:center; padding:10px 8px;">
      <div style="font-size:17px; color:#111827; font-weight:600; letter-spacing:0.2px;">Reports List</div>
    </td>
    <td style="width:34%; vertical-align:middle; text-align:right; padding:10px 4px 12px 8px;">
      <div style="font-size:10px; color:#6B7280;">Date &nbsp;<span style="color:#111827; font-weight:600;"><%= @time.strftime("%d/%b/%Y") %></span></div>
      <div style="font-size:10px; color:#6B7280; margin-top:4px;">Time &nbsp;<span style="color:#111827; font-weight:600;"><%= @time.strftime("%I:%M %p") %></span></div>
    </td>
  </tr>
</table>


        <div>
          <table class="custom-table">
            <thead class="t_bg">
              <tr>
                <th class="text-center">ID</th>
                <th class="text-center">Code</th>
                <th class="text-center">Title</th>
                <th class="text-center">Description</th>
                <th class="text-center">Link</th>
                <th class="text-center">Report Model</th>
                <th class="text-center">Extra JSON</th>
              </tr>
            </thead>
            <tbody>
              <% data.each_with_index do |it, index| %>
                <tr>
                  <td class="text-center" width="80"><%= it['id'] %></td>
                  <td class="text-center" width="100"><%= it['code'] %></td>
                  <td class="text-center"><%= it['title'] %></td>
                  <td class="text-center"><%= it['description'] %></td>
                  <td class="text-center"><%= it['link'] %></td>
                  <td class="text-center"><%= it['report_model'] %></td>
                  <td class="text-center"><%= it['extra_json'] %></td>
                </tr>
              <% end %>
            </tbody>
          </table>

      HTML
    },
    {
      title: "Reports PDF for show",
      table_name: "reports",
      method_name: "show",
      extra_settings: {
        header: true,
        footer: true,
        page_size: "A4",
        orientation: "Portrait"
      }.to_json,
      content: <<~HTML
        <% @time = Time.zone.now %>
                <table style="width:100%; border-collapse:collapse; margin:4px 0 18px 0; border-bottom:1px solid #E5E7EB;">
  <tr>
    <td style="width:34%; vertical-align:middle; padding:10px 12px 12px 10px;"></td>
    <td style="width:32%; vertical-align:middle; text-align:center; padding:10px 8px;">
      <div style="font-size:17px; color:#111827; font-weight:600; letter-spacing:0.2px;">Reports List</div>
    </td>
    <td style="width:34%; vertical-align:middle; text-align:right; padding:10px 4px 12px 8px;">
      <div style="font-size:10px; color:#6B7280;">Date &nbsp;<span style="color:#111827; font-weight:600;"><%= @time.strftime("%d/%b/%Y") %></span></div>
      <div style="font-size:10px; color:#6B7280; margin-top:4px;">Time &nbsp;<span style="color:#111827; font-weight:600;"><%= @time.strftime("%I:%M %p") %></span></div>
    </td>
  </tr>
</table>


        <div>
          <table class="custom-table">
            <thead class="t_bg">
              <tr>
                <th class="text-center">ID</th>
                <th class="text-center">Code</th>
                <th class="text-center">Title</th>
                <th class="text-center">Description</th>
                <th class="text-center">Link</th>
                <th class="text-center">Report Model</th>
                <th class="text-center">Extra JSON</th>
              </tr>
            </thead>
            <tbody>
              <% data.each_with_index do |it, index| %>
                <tr>
                  <td class="text-center" width="80"><%= it['id'] %></td>
                  <td class="text-center" width="100"><%= it['code'] %></td>
                  <td class="text-center"><%= it['title'] %></td>
                  <td class="text-center"><%= it['description'] %></td>
                  <td class="text-center"><%= it['link'] %></td>
                  <td class="text-center"><%= it['report_model'] %></td>
                  <td class="text-center"><%= it['extra_json'] %></td>
                </tr>
              <% end %>
            </tbody>
          </table>

      HTML
    },
    {
      title: "PdfTemplateElements PDF for index",
      table_name: "pdf_template_elements",
      method_name: "index",
      extra_settings: {
        header: true,
        footer: true,
        page_size: "A4",
        orientation: "Portrait"
      }.to_json,
      content: <<~HTML
        <% @time = Time.zone.now %>
                <table style="width:100%; border-collapse:collapse; margin:4px 0 18px 0; border-bottom:1px solid #E5E7EB;">
  <tr>
    <td style="width:34%; vertical-align:middle; padding:10px 12px 12px 10px;"></td>
    <td style="width:32%; vertical-align:middle; text-align:center; padding:10px 8px;">
      <div style="font-size:17px; color:#111827; font-weight:600; letter-spacing:0.2px;">PdfTemplateElements List</div>
    </td>
    <td style="width:34%; vertical-align:middle; text-align:right; padding:10px 4px 12px 8px;">
      <div style="font-size:10px; color:#6B7280;">Date &nbsp;<span style="color:#111827; font-weight:600;"><%= @time.strftime("%d/%b/%Y") %></span></div>
      <div style="font-size:10px; color:#6B7280; margin-top:4px;">Time &nbsp;<span style="color:#111827; font-weight:600;"><%= @time.strftime("%I:%M %p") %></span></div>
    </td>
  </tr>
</table>


        <div>
          <table class="custom-table">
            <thead class="t_bg">
              <tr>
                <th class="text-center">ID</th>
                <th class="text-center">Code</th>
                <th class="text-center">Title</th>
                <th class="text-center">PDF Template</th>
                <th class="text-center">Comment</th>
                <th class="text-center">Content</th>
              </tr>
            </thead>
            <tbody>
              <% data.each_with_index do |it, index| %>
                <tr>
                  <td class="text-center" width="80"><%= it['id'] %></td>
                  <td class="text-center" width="100"><%= it['code'] %></td>
                  <td class="text-center"><%= it['title'] %></td>
                  <td class="text-center"><%= PdfTemplate.find_by(id: it['pdf_template_id'])&.title || it['pdf_template_id'] %></td>
                  <td class="text-center"><%= it['comment'] %></td>
                  <td class="text-center"><%= it['content'] %></td>
                </tr>
              <% end %>
            </tbody>
          </table>

      HTML
    },
    {
      title: "PdfTemplateElements PDF for show",
      table_name: "pdf_template_elements",
      method_name: "show",
      extra_settings: {
        header: true,
        footer: true,
        page_size: "A4",
        orientation: "Portrait"
      }.to_json,
      content: <<~HTML
        <% @time = Time.zone.now %>
                <table style="width:100%; border-collapse:collapse; margin:4px 0 18px 0; border-bottom:1px solid #E5E7EB;">
  <tr>
    <td style="width:34%; vertical-align:middle; padding:10px 12px 12px 10px;"></td>
    <td style="width:32%; vertical-align:middle; text-align:center; padding:10px 8px;">
      <div style="font-size:17px; color:#111827; font-weight:600; letter-spacing:0.2px;">PdfTemplateElements List</div>
    </td>
    <td style="width:34%; vertical-align:middle; text-align:right; padding:10px 4px 12px 8px;">
      <div style="font-size:10px; color:#6B7280;">Date &nbsp;<span style="color:#111827; font-weight:600;"><%= @time.strftime("%d/%b/%Y") %></span></div>
      <div style="font-size:10px; color:#6B7280; margin-top:4px;">Time &nbsp;<span style="color:#111827; font-weight:600;"><%= @time.strftime("%I:%M %p") %></span></div>
    </td>
  </tr>
</table>


        <div>
          <table class="custom-table">
            <thead class="t_bg">
              <tr>
                <th class="text-center">ID</th>
                <th class="text-center">Code</th>
                <th class="text-center">Title</th>
                <th class="text-center">PDF Template</th>
                <th class="text-center">Comment</th>
                <th class="text-center">Content</th>
              </tr>
            </thead>
            <tbody>
              <% data.each_with_index do |it, index| %>
                <tr>
                  <td class="text-center" width="80"><%= it['id'] %></td>
                  <td class="text-center" width="100"><%= it['code'] %></td>
                  <td class="text-center"><%= it['title'] %></td>
                  <td class="text-center"><%= PdfTemplate.find_by(id: it['pdf_template_id'])&.title || it['pdf_template_id'] %></td>
                  <td class="text-center"><%= it['comment'] %></td>
                  <td class="text-center"><%= it['content'] %></td>
                </tr>
              <% end %>
            </tbody>
          </table>

      HTML
    },
    {
      title: "Accounts PDF for index",
      table_name: "accounts",
      method_name: "index",
      extra_settings: {
        header: true,
        footer: true,
        page_size: "A4",
        orientation: "Portrait"
      }.to_json,
      content: <<~HTML
        <% @time = Time.zone.now %>
                <table style="width:100%; border-collapse:collapse; margin:4px 0 18px 0; border-bottom:1px solid #E5E7EB;">
  <tr>
    <td style="width:34%; vertical-align:middle; padding:10px 12px 12px 10px;"></td>
    <td style="width:32%; vertical-align:middle; text-align:center; padding:10px 8px;">
      <div style="font-size:17px; color:#111827; font-weight:600; letter-spacing:0.2px;">Accounts List</div>
    </td>
    <td style="width:34%; vertical-align:middle; text-align:right; padding:10px 4px 12px 8px;">
      <div style="font-size:10px; color:#6B7280;">Date &nbsp;<span style="color:#111827; font-weight:600;"><%= @time.strftime("%d/%b/%Y") %></span></div>
      <div style="font-size:10px; color:#6B7280; margin-top:4px;">Time &nbsp;<span style="color:#111827; font-weight:600;"><%= @time.strftime("%I:%M %p") %></span></div>
    </td>
  </tr>
</table>


        <div>
          <table class="custom-table">
            <thead class="t_bg">
              <tr>
                <th class="text-center">ID</th>
                <th class="text-center">Code</th>
                <th class="text-center">Title</th>
                <th class="text-center">Bank Name</th>
                <th class="text-center">IBAN Number</th>
                <th class="text-center">Amount</th>
                <th class="text-center">Comment</th>
                <th class="text-center">User</th>
                <th class="text-center">Default Account</th>
                <th class="text-center">Chart of Account</th>

              </tr>
            </thead>
            <tbody>
              <% data.each do |it| %>
                <tr>
                  <td class="text-center"><%= it['id'] %></td>
                  <td class="text-center"><%= it['code'] %></td>
                  <td class="text-center"><%= it['title'] %></td>
                  <td class="text-center"><%= it['bank_name'] %></td>
                  <td class="text-center"><%= it['iban_number'] %></td>
                  <td class="text-center"><%= it['amount'] %></td>
                  <td class="text-center"><%= it['comment'] %></td>
                  <td class="text-center"><%= it['user_id'] %></td>
                  <td class="text-center"><%= it['default_account'] %></td>
                  <td class="text-center"><%= it['chart_of_account_id'] %></td>

                </tr>
              <% end %>
            </tbody>
          </table>

      HTML
    },
    {
      title: "Accounts PDF for show",
      table_name: "accounts",
      method_name: "show",
      extra_settings: {
        header: true,
        footer: true,
        page_size: "A4",
        orientation: "Portrait"
      }.to_json,
      content: <<~HTML
        <% @time = Time.zone.now %>
                <table style="width:100%; border-collapse:collapse; margin:4px 0 18px 0; border-bottom:1px solid #E5E7EB;">
  <tr>
    <td style="width:34%; vertical-align:middle; padding:10px 12px 12px 10px;"></td>
    <td style="width:32%; vertical-align:middle; text-align:center; padding:10px 8px;">
      <div style="font-size:17px; color:#111827; font-weight:600; letter-spacing:0.2px;">Accounts List</div>
    </td>
    <td style="width:34%; vertical-align:middle; text-align:right; padding:10px 4px 12px 8px;">
      <div style="font-size:10px; color:#6B7280;">Date &nbsp;<span style="color:#111827; font-weight:600;"><%= @time.strftime("%d/%b/%Y") %></span></div>
      <div style="font-size:10px; color:#6B7280; margin-top:4px;">Time &nbsp;<span style="color:#111827; font-weight:600;"><%= @time.strftime("%I:%M %p") %></span></div>
    </td>
  </tr>
</table>


        <div>
          <table class="custom-table">
            <thead class="t_bg">
              <tr>
                <th class="text-center">ID</th>
                <th class="text-center">Code</th>
                <th class="text-center">Title</th>
                <th class="text-center">Bank Name</th>
                <th class="text-center">IBAN Number</th>
                <th class="text-center">Amount</th>
                <th class="text-center">Comment</th>
                <th class="text-center">User</th>
                <th class="text-center">Default Account</th>
                <th class="text-center">Chart of Account</th>

              </tr>
            </thead>
            <tbody>
              <% data.each do |it| %>
                <tr>
                  <td class="text-center"><%= it['id'] %></td>
                  <td class="text-center"><%= it['code'] %></td>
                  <td class="text-center"><%= it['title'] %></td>
                  <td class="text-center"><%= it['bank_name'] %></td>
                  <td class="text-center"><%= it['iban_number'] %></td>
                  <td class="text-center"><%= it['amount'] %></td>
                  <td class="text-center"><%= it['comment'] %></td>
                  <td class="text-center"><%= it['user_id'] %></td>
                  <td class="text-center"><%= it['default_account'] %></td>
                  <td class="text-center"><%= it['chart_of_account_id'] %></td>

                </tr>
              <% end %>
            </tbody>
          </table>

      HTML
    },
    {
      title: "Users PDF for index",
      table_name: "users",
      method_name: "index",
      extra_settings: {
        header: true,
        footer: true,
        page_size: "A4",
        orientation: "Portrait"
      }.to_json,
      content: <<~HTML
        <% @time = Time.zone.now %>
        <table style="width:100%; border-collapse:collapse; margin:4px 0 18px 0; border-bottom:1px solid #E5E7EB;">
  <tr>
    <td style="width:34%; vertical-align:middle; padding:10px 12px 12px 10px;"></td>
    <td style="width:32%; vertical-align:middle; text-align:center; padding:10px 8px;">
      <div style="font-size:17px; color:#111827; font-weight:600; letter-spacing:0.2px;">User List</div>
    </td>
    <td style="width:34%; vertical-align:middle; text-align:right; padding:10px 4px 12px 8px;">
      <div style="font-size:10px; color:#6B7280;">Date &nbsp;<span style="color:#111827; font-weight:600;"><%= @time.strftime("%d/%b/%Y") %></span></div>
      <div style="font-size:10px; color:#6B7280; margin-top:4px;">Time &nbsp;<span style="color:#111827; font-weight:600;"><%= @time.strftime("%I:%M %p") %></span></div>
    </td>
  </tr>
</table>

        <div>
          <table class="custom-table">
            <thead class="t_bg">
              <tr>
                <th class="text-center">ID</th>
                <th class="text-center">Name</th>
                <th class="text-center">User Name</th>
                <th class="text-center">Email</th>
                <th class="text-center">Roles</th>
                <th class="text-center">City</th>
                <th class="text-center">Phone</th>
                <th class="text-center">Address</th>
                <th class="text-center">Fax</th>
                <th class="text-center">Creator</th>
              </tr>
            </thead>
            <tbody>
              <% data.each do |it| %>
                <tr>
                  <td class="text-center"><%= it['id'] %></td>
                  <td class="text-center"><%= it['name'] %></td>
                  <td class="text-center"><%= it['user_name'] %></td>
                  <td class="text-center"><%= it['email'] %></td>
                  <td class="text-center"><%= it['roles_mask'] %></td>
                  <td class="text-center"><%= it['city'] %></td>
                  <td class="text-center"><%= it['phone'] %></td>
                  <td class="text-center"><%= it['address'] %></td>
                  <td class="text-center"><%= it['fax'] %></td>
                  <td class="text-center"><%= it['created_by_id'] %></td>
                </tr>
              <% end %>
            </tbody>
          </table>

      HTML
    },
    {
      title: "Users PDF for show",
      table_name: "users",
      method_name: "show",
      extra_settings: {
        header: true,
        footer: true,
        page_size: "A4",
        orientation: "Portrait"
      }.to_json,
      content: <<~HTML
        <% @time = Time.zone.now %>
        <table style="width:100%; border-collapse:collapse; margin:4px 0 18px 0; border-bottom:1px solid #E5E7EB;">
  <tr>
    <td style="width:34%; vertical-align:middle; padding:10px 12px 12px 10px;"></td>
    <td style="width:32%; vertical-align:middle; text-align:center; padding:10px 8px;">
      <div style="font-size:17px; color:#111827; font-weight:600; letter-spacing:0.2px;">User List</div>
    </td>
    <td style="width:34%; vertical-align:middle; text-align:right; padding:10px 4px 12px 8px;">
      <div style="font-size:10px; color:#6B7280;">Date &nbsp;<span style="color:#111827; font-weight:600;"><%= @time.strftime("%d/%b/%Y") %></span></div>
      <div style="font-size:10px; color:#6B7280; margin-top:4px;">Time &nbsp;<span style="color:#111827; font-weight:600;"><%= @time.strftime("%I:%M %p") %></span></div>
    </td>
  </tr>
</table>

        <div>
          <table class="custom-table">
            <thead class="t_bg">
              <tr>
                <th class="text-center">ID</th>
                <th class="text-center">Name</th>
                <th class="text-center">User Name</th>
                <th class="text-center">Email</th>
                <th class="text-center">Roles</th>
                <th class="text-center">City</th>
                <th class="text-center">Phone</th>
                <th class="text-center">Address</th>
                <th class="text-center">Fax</th>
                <th class="text-center">Creator</th>
              </tr>
            </thead>
            <tbody>
              <% data.each do |it| %>
                <tr>
                  <td class="text-center"><%= it['id'] %></td>
                  <td class="text-center"><%= it['name'] %></td>
                  <td class="text-center"><%= it['user_name'] %></td>
                  <td class="text-center"><%= it['email'] %></td>
                  <td class="text-center"><%= it['roles_mask'] %></td>
                  <td class="text-center"><%= it['city'] %></td>
                  <td class="text-center"><%= it['phone'] %></td>
                  <td class="text-center"><%= it['address'] %></td>
                  <td class="text-center"><%= it['fax'] %></td>
                  <td class="text-center"><%= it['created_by_id'] %></td>
                </tr>
              <% end %>
            </tbody>
          </table>

      HTML
    },
    {
      title: "Account Types pdf for index",
      table_name: "account_types",
      method_name: "index",
      extra_settings: {
        header: true,
        footer: true,
        page_size: "A4",
        orientation: "Portrait"
      }.to_json,
      content: <<~HTML
        <% @time = Time.zone.now %>
        <table style="width:100%; border-collapse:collapse; margin:4px 0 18px 0; border-bottom:1px solid #E5E7EB;">
  <tr>
    <td style="width:34%; vertical-align:middle; padding:10px 12px 12px 10px;"></td>
    <td style="width:32%; vertical-align:middle; text-align:center; padding:10px 8px;">
      <div style="font-size:17px; color:#111827; font-weight:600; letter-spacing:0.2px;">Account Types List</div>
    </td>
    <td style="width:34%; vertical-align:middle; text-align:right; padding:10px 4px 12px 8px;">
      <div style="font-size:10px; color:#6B7280;">Date &nbsp;<span style="color:#111827; font-weight:600;"><%= @time.strftime("%d/%b/%Y") %></span></div>
      <div style="font-size:10px; color:#6B7280; margin-top:4px;">Time &nbsp;<span style="color:#111827; font-weight:600;"><%= @time.strftime("%I:%M %p") %></span></div>
    </td>
  </tr>
</table>

        <div>
          <table class="custom-table">
            <thead class="t_bg">
              <tr>
                <th class="text-center">ID</th>
                <th class="text-center">Code</th>
                <th class="text-center">Title</th>
                <th class="text-center">Comment</th>
              </tr>
            </thead>
            <tbody>
              <% data.each_with_index do |it, index| %>
                <tr>
                  <td class="text-center" width="80"><%= it['id'] %></td>
                  <td class="text-center" width="100"><%= it['code'] %></td>
                  <td class="text-center"><%= it['title'] %></td>
                  <td class="text-center"><%= it['comment'] %></td>
                </tr>
              <% end %>
            </tbody>
          </table>

      HTML
    },
    {
      title: "Account Types pdf for show",
      table_name: "account_types",
      method_name: "show",
      extra_settings: {
        header: true,
        footer: true,
        page_size: "A4",
        orientation: "Portrait"
      }.to_json,
      content: <<~HTML
        <% @time = Time.zone.now %>
        <table style="width:100%; border-collapse:collapse; margin:4px 0 18px 0; border-bottom:1px solid #E5E7EB;">
  <tr>
    <td style="width:34%; vertical-align:middle; padding:10px 12px 12px 10px;"></td>
    <td style="width:32%; vertical-align:middle; text-align:center; padding:10px 8px;">
      <div style="font-size:17px; color:#111827; font-weight:600; letter-spacing:0.2px;">Account Types List</div>
    </td>
    <td style="width:34%; vertical-align:middle; text-align:right; padding:10px 4px 12px 8px;">
      <div style="font-size:10px; color:#6B7280;">Date &nbsp;<span style="color:#111827; font-weight:600;"><%= @time.strftime("%d/%b/%Y") %></span></div>
      <div style="font-size:10px; color:#6B7280; margin-top:4px;">Time &nbsp;<span style="color:#111827; font-weight:600;"><%= @time.strftime("%I:%M %p") %></span></div>
    </td>
  </tr>
</table>

        <div>
          <table class="custom-table">
            <thead class="t_bg">
              <tr>
                <th class="text-center">ID</th>
                <th class="text-center">Code</th>
                <th class="text-center">Title</th>
                <th class="text-center">Comment</th>
              </tr>
            </thead>
            <tbody>
              <% data.each_with_index do |it, index| %>
                <tr>
                  <td class="text-center" width="80"><%= it['id'] %></td>
                  <td class="text-center" width="100"><%= it['code'] %></td>
                  <td class="text-center"><%= it['title'] %></td>
                  <td class="text-center"><%= it['comment'] %></td>
                </tr>
              <% end %>
            </tbody>
          </table>

      HTML
    },
    {
      title: "SysUsers PDF for index",
      table_name: "sys_users",
      method_name: "index",
      extra_settings: {
        header: true,
        footer: true,
        page_size: "A4",
        orientation: "Portrait"
      }.to_json,
      content: <<~HTML
        <% @time = Time.zone.now %>
        <% @sys_user_balance = 0 %>
        <table style="width:100%; border-collapse:collapse; margin:4px 0 18px 0; border-bottom:1px solid #E5E7EB;">
          <tr>
            <td style="width:40%; vertical-align:middle; padding:8px 10px; font-size:10px; color:#111827; white-space:nowrap;"></td>
            <td style="width:20%; vertical-align:middle; text-align:center; padding:8px; font-size:17px; color:#111827; font-weight:600; letter-spacing:0.2px;">Parties Details</td>
            <td style="width:40%; vertical-align:middle; text-align:right; padding:8px 10px; font-size:10px; color:#6B7280; white-space:nowrap;">
              Date: <strong style="color:#111827;"><%= @time.strftime("%d/%b/%Y") %></strong>
              <span style="color:#9CA3AF; margin:0 6px;">|</span>
              Time: <strong style="color:#111827;"><%= @time.strftime("%I:%M %p") %></strong>
            </td>
          </tr>
        </table>


        <div>
          <table class="custom-table">
            <thead class="t_bg">
              <tr>
                <th class="text-center">ID</th>
                <th class="text-center">Code</th>
                <th class="text-center">Name</th>
                <th class="text-center">User Group</th>
                <th class="text-center">Status</th>
                <th class="text-center">Occupation</th>
                <th class="text-center">Opening Balance</th>
                <th class="text-center">Balance</th>
                <th class="text-center">Jama/Benam</th>
                <th class="text-center">Mobile</th>
                <th class="text-center">Address</th>
              </tr>
            </thead>
            <tbody>
              <% data.each do |sys_user| %>
                <% @sys_user_balance += sys_user['balance'].to_f.abs %>
                <tr>
                  <td class="text-center"><%= sys_user['id'] %></td>
                  <td class="text-center"><%= sys_user['code'] %></td>
                  <td class="text-center"><%= sys_user['name'] %></td>
                  <td class="text-center"><%= sys_user['user_group'] %></td>
                  <td class="text-center"><%= sys_user['status'] %></td>
                  <td class="text-center"><%= sys_user['occupation'] %></td>
                  <td class="text-center"><%= sys_user['opening_balance'] %></td>
                  <td class="text-center"><%= number_with_delimiter(sys_user['balance'].to_f.round(2)) %></td>
                  <td class="text-center"><%= sys_user['jama_benam'] %></td>
                  <td class="text-center"><%= sys_user['mobile'] %></td>
                  <td class="text-center"><%= sys_user['address'] %></td>
                </tr>
              <% end %>
              <tr class="lite-gray">
                <th class="t_one">Total</th>
                <td colspan="6"></td>
                <td><h4><%= number_with_delimiter(@sys_user_balance) %></h4></td>
                <td colspan="3"></td>
              </tr>
            </tbody>
          </table>

      HTML
    },
    {
      title: "SysUsers PDF for show",
      table_name: "sys_users",
      method_name: "show",
      extra_settings: {
        header: true,
        footer: true,
        page_size: "A4",
        orientation: "Portrait"
      }.to_json,
      content: <<~HTML
        <% @time = Time.zone.now %>
        <% @sys_user_balance = 0 %>
        <table style="width:100%; border-collapse:collapse; margin:4px 0 18px 0; border-bottom:1px solid #E5E7EB;">
          <tr>
            <td style="width:40%; vertical-align:middle; padding:8px 10px; font-size:10px; color:#111827; white-space:nowrap;"></td>
            <td style="width:20%; vertical-align:middle; text-align:center; padding:8px; font-size:17px; color:#111827; font-weight:600; letter-spacing:0.2px;">Parties Details</td>
            <td style="width:40%; vertical-align:middle; text-align:right; padding:8px 10px; font-size:10px; color:#6B7280; white-space:nowrap;">
              Date: <strong style="color:#111827;"><%= @time.strftime("%d/%b/%Y") %></strong>
              <span style="color:#9CA3AF; margin:0 6px;">|</span>
              Time: <strong style="color:#111827;"><%= @time.strftime("%I:%M %p") %></strong>
            </td>
          </tr>
        </table>


        <div>
          <table class="custom-table">
            <thead class="t_bg">
              <tr>
                <th class="text-center">ID</th>
                <th class="text-center">Code</th>
                <th class="text-center">Name</th>
                <th class="text-center">User Group</th>
                <th class="text-center">Status</th>
                <th class="text-center">Occupation</th>
                <th class="text-center">Opening Balance</th>
                <th class="text-center">Balance</th>
                <th class="text-center">Jama/Benam</th>
                <th class="text-center">Mobile</th>
                <th class="text-center">Address</th>
              </tr>
            </thead>
            <tbody>
              <% data.each do |sys_user| %>
                <% @sys_user_balance += sys_user['balance'].to_f %>
                <tr>
                  <td class="text-center"><%= sys_user['id'] %></td>
                  <td class="text-center"><%= sys_user['code'] %></td>
                  <td class="text-center"><%= sys_user['name'] %></td>
                  <td class="text-center"><%= sys_user['user_group'] %></td>
                  <td class="text-center"><%= sys_user['status'] %></td>
                  <td class="text-center"><%= sys_user['occupation'] %></td>
                  <td class="text-center"><%= sys_user['opening_balance'] %></td>
                  <td class="text-center"><%= number_with_delimiter(sys_user['balance'].to_f.round(2)) %></td>
                  <td class="text-center"><%= sys_user['jama_benam'] %></td>
                  <td class="text-center"><%= sys_user['mobile'] %></td>
                  <td class="text-center"><%= sys_user['address'] %></td>
                </tr>
              <% end %>
              <tr class="lite-gray">
                <th class="t_one">Total</th>
                <td colspan="6"></td>
                <td><h4><%= number_with_delimiter(@sys_user_balance) %></h4></td>
                <td colspan="3"></td>
              </tr>
            </tbody>
          </table>

      HTML
    },
    {
      title: "SysUser PDF for Payables",
      table_name: "sys_users",
      method_name: "payable",
      extra_settings: {
        header: true,
        footer: true,
        page_size: "A4",
        orientation: "Portrait"
      }.to_json,
      content: <<~HTML
        <% @time = Time.zone.now %>
        <% @sys_user_balance = 0 %>
        <% @count = 0 %>

                <table style="width:100%; border-collapse:collapse; margin:4px 0 18px 0; border-bottom:1px solid #E5E7EB;">
  <tr>
    <td style="width:34%; vertical-align:middle; padding:10px 12px 12px 10px;"></td>
    <td style="width:32%; vertical-align:middle; text-align:center; padding:10px 8px;">
      <div style="font-size:17px; color:#111827; font-weight:600; letter-spacing:0.2px;">Payable Details</div>
    </td>
    <td style="width:34%; vertical-align:middle; text-align:right; padding:10px 4px 12px 8px;">
      <div style="font-size:10px; color:#6B7280;">Date &nbsp;<span style="color:#111827; font-weight:600;"><%= @time.strftime("%d/%b/%Y") %></span></div>
      <div style="font-size:10px; color:#6B7280; margin-top:4px;">Time &nbsp;<span style="color:#111827; font-weight:600;"><%= @time.strftime("%I:%M %p") %></span></div>
    </td>
  </tr>
</table>


        <div>
          <table class="custom-table">
            <thead class="t_bg">
              <tr>
                <th class="text-center">#</th>
                <th class="text-center">Code</th>
                <th class="text-center">Name</th>
                <th class="text-center">User Type</th>
                <th class="text-center">User Group</th>
                <th class="text-center">Balance</th>
                <th class="text-center">Last Payment</th>
              </tr>
            </thead>

            <tbody>
              <% data.each do |sys_user| %>
                <% if sys_user['balance'].to_f > 0 %>
                  <%
                    ledger_books = sys_user['ledger_books']
                    raw_date = if ledger_books.present? && ledger_books.last['created_at'].present?
                                ledger_books.last['created_at']
                              else
                                sys_user['created_at']
                              end
                    date = raw_date.present? ? Time.zone.parse(raw_date.to_s) : nil
                  %>

                  <tr class="text-center <%= ((date && (DateTime.now.to_datetime - date.to_datetime).to_i > 30) && sys_user['balance'].to_f != 0) ? 'lite-gray' : '' %>">
                    <td><%= @count += 1 %></td>
                    <td><%= sys_user['code'] %></td>
                    <td><b><%= sys_user['name'] %></b></td>
                    <td><%= sys_user['user_type'] %></td>
                    <td><%= sys_user['user_group'] %></td>
                    <td>
                      <b>
                        <%= number_with_delimiter(sys_user['balance'].to_f.abs) %>
                        <% @sys_user_balance += sys_user['balance'].to_f.abs %>
                      </b>
                    </td>
                    <td><%= date.strftime("%d/%b/%y, %I:%M %p") if date.present? %></td>
                  </tr>
                <% end %>
              <% end %>

              <tr class="lite-gray text-center">
                <th>Total</th>
                <td><%= @count %></td>
                <td></td>
                <td></td>
                <td></td>
                <td><h4><%= number_with_delimiter(@sys_user_balance) %></h4></td>
                <td></td>
              </tr>
            </tbody>
          </table>

      HTML
    },
    {
      title: "SysUser PDF for Receiveable",
      table_name: "sys_users",
      method_name: "receiveable",
      extra_settings: {
        header: true,
        footer: true,
        page_size: "A4",
        orientation: "Portrait"
      }.to_json,
      content: <<~HTML
        <% @time = Time.zone.now %>
        <% @sys_user_balance = 0 %>
        <% @count = 0 %>

                <table style="width:100%; border-collapse:collapse; margin:4px 0 18px 0; border-bottom:1px solid #E5E7EB;">
  <tr>
    <td style="width:34%; vertical-align:middle; padding:10px 12px 12px 10px;"></td>
    <td style="width:32%; vertical-align:middle; text-align:center; padding:10px 8px;">
      <div style="font-size:17px; color:#111827; font-weight:600; letter-spacing:0.2px;">Receivable Details</div>
    </td>
    <td style="width:34%; vertical-align:middle; text-align:right; padding:10px 4px 12px 8px;">
      <div style="font-size:10px; color:#6B7280;">Date &nbsp;<span style="color:#111827; font-weight:600;"><%= @time.strftime("%d/%b/%Y") %></span></div>
      <div style="font-size:10px; color:#6B7280; margin-top:4px;">Time &nbsp;<span style="color:#111827; font-weight:600;"><%= @time.strftime("%I:%M %p") %></span></div>
    </td>
  </tr>
</table>


        <div>
          <table class="custom-table">
            <thead class="t_bg">
              <tr>
                <th class="text-center">#</th>
                <th class="text-center">Code</th>
                <th class="text-center">Name</th>
                <th class="text-center">User Type</th>
                <th class="text-center">User Group</th>
                <th class="text-center">Balance</th>
                <th class="text-center">Last Payment</th>
              </tr>
            </thead>

            <tbody>
              <% data.each do |sys_user| %>
                <% if sys_user['balance'].to_f < 0 %>
                  <%
                    ledger_books = sys_user['ledger_books']
                    raw_date = if ledger_books.present? && ledger_books.last['created_at'].present?
                                ledger_books.last['created_at']
                              else
                                sys_user['created_at']
                              end
                    date = raw_date.present? ? Time.zone.parse(raw_date.to_s) : nil
                  %>

                  <tr class="text-center <%= ((date && (DateTime.now.to_datetime - date.to_datetime).to_i > 30) && sys_user['balance'].to_f != 0) ? 'lite-gray' : '' %>">
                    <td><%= @count += 1 %></td>
                    <td><%= sys_user['code'] %></td>
                    <td><b><%= sys_user['name'] %></b></td>
                    <td><%= sys_user['user_type'] %></td>
                    <td><%= sys_user['user_group'] %></td>
                    <td>
                      <b>
                        <%= number_with_delimiter(sys_user['balance'].to_f.abs) %>
                        <% @sys_user_balance += sys_user['balance'].to_f.abs %>
                      </b>
                    </td>
                    <td><%= date.strftime("%d/%b/%y, %I:%M %p") if date.present? %></td>
                  </tr>
                <% end %>
              <% end %>

              <tr class="lite-gray text-center">
                <th>Total</th>
                <td><%= @count %></td>
                <td></td>
                <td></td>
                <td></td>
                <td><h4><%= number_with_delimiter(@sys_user_balance) %></h4></td>
                <td></td>
              </tr>
            </tbody>
          </table>

      HTML
    },
    {
      title: "User Types pdf for index",
      table_name: "user_types",
      method_name: "index",
      extra_settings: {
        header: true,
        footer: true,
        page_size: "A4",
        orientation: "Portrait"
      }.to_json,
      content: <<~HTML
        <% @time = Time.zone.now %>
                <table style="width:100%; border-collapse:collapse; margin:4px 0 18px 0; border-bottom:1px solid #E5E7EB;">
  <tr>
    <td style="width:34%; vertical-align:middle; padding:10px 12px 12px 10px;"></td>
    <td style="width:32%; vertical-align:middle; text-align:center; padding:10px 8px;">
      <div style="font-size:17px; color:#111827; font-weight:600; letter-spacing:0.2px;">User Types List</div>
    </td>
    <td style="width:34%; vertical-align:middle; text-align:right; padding:10px 4px 12px 8px;">
      <div style="font-size:10px; color:#6B7280;">Date &nbsp;<span style="color:#111827; font-weight:600;"><%= @time.strftime("%d/%b/%Y") %></span></div>
      <div style="font-size:10px; color:#6B7280; margin-top:4px;">Time &nbsp;<span style="color:#111827; font-weight:600;"><%= @time.strftime("%I:%M %p") %></span></div>
    </td>
  </tr>
</table>


        <div>
          <table class="custom-table">
            <thead class="t_bg">
              <tr>
                <th class="text-center">ID</th>
                <th class="text-center">Code</th>
                <th class="text-center">Title</th>
                <th class="text-center">Discount %</th>
                <th class="text-center">Discount Amount</th>
                <th class="text-center">Comment</th>
              </tr>
            </thead>
            <tbody>
              <% data.each_with_index do |it, index| %>
                <tr>
                  <td class="text-center" width="80"><%= it['id'] %></td>
                  <td class="text-center" width="100"><%= it['code'] %></td>
                  <td class="text-center"><%= it['title'] %></td>
                  <td class="text-center"><%= it['discount_by_percentage'] %></td>
                  <td class="text-center"><%= it['discount_by_amount'] %></td>
                  <td class="text-center"><%= it['comment'] %></td>
                </tr>
              <% end %>
            </tbody>
          </table>

      HTML
    },
    {
      title: "User Types pdf for show",
      table_name: "user_types",
      method_name: "show",
      extra_settings: {
        header: true,
        footer: true,
        page_size: "A4",
        orientation: "Portrait"
      }.to_json,
      content: <<~HTML
        <% @time = Time.zone.now %>
                <table style="width:100%; border-collapse:collapse; margin:4px 0 18px 0; border-bottom:1px solid #E5E7EB;">
  <tr>
    <td style="width:34%; vertical-align:middle; padding:10px 12px 12px 10px;"></td>
    <td style="width:32%; vertical-align:middle; text-align:center; padding:10px 8px;">
      <div style="font-size:17px; color:#111827; font-weight:600; letter-spacing:0.2px;">User Types List</div>
    </td>
    <td style="width:34%; vertical-align:middle; text-align:right; padding:10px 4px 12px 8px;">
      <div style="font-size:10px; color:#6B7280;">Date &nbsp;<span style="color:#111827; font-weight:600;"><%= @time.strftime("%d/%b/%Y") %></span></div>
      <div style="font-size:10px; color:#6B7280; margin-top:4px;">Time &nbsp;<span style="color:#111827; font-weight:600;"><%= @time.strftime("%I:%M %p") %></span></div>
    </td>
  </tr>
</table>


        <div>
          <table class="custom-table">
            <thead class="t_bg">
              <tr>
                <th class="text-center">ID</th>
                <th class="text-center">Code</th>
                <th class="text-center">Title</th>
                <th class="text-center">Discount %</th>
                <th class="text-center">Discount Amount</th>
                <th class="text-center">Comment</th>
              </tr>
            </thead>
            <tbody>
              <% data.each_with_index do |it, index| %>
                <tr>
                  <td class="text-center" width="80"><%= it['id'] %></td>
                  <td class="text-center" width="100"><%= it['code'] %></td>
                  <td class="text-center"><%= it['title'] %></td>
                  <td class="text-center"><%= it['discount_by_percentage'] %></td>
                  <td class="text-center"><%= it['discount_by_amount'] %></td>
                  <td class="text-center"><%= it['comment'] %></td>
                </tr>
              <% end %>
            </tbody>
          </table>

      HTML
    },
    {
      title: "User Groups pdf for index",
      table_name: "user_groups",
      method_name: "index",
      extra_settings: {
        header: true,
        footer: true,
        page_size: "A4",
        orientation: "Portrait"
      }.to_json,
      content: <<~HTML
        <% @time = Time.zone.now %>
                <table style="width:100%; border-collapse:collapse; margin:4px 0 18px 0; border-bottom:1px solid #E5E7EB;">
  <tr>
    <td style="width:34%; vertical-align:middle; padding:10px 12px 12px 10px;"></td>
    <td style="width:32%; vertical-align:middle; text-align:center; padding:10px 8px;">
      <div style="font-size:17px; color:#111827; font-weight:600; letter-spacing:0.2px;">User Groups List</div>
    </td>
    <td style="width:34%; vertical-align:middle; text-align:right; padding:10px 4px 12px 8px;">
      <div style="font-size:10px; color:#6B7280;">Date &nbsp;<span style="color:#111827; font-weight:600;"><%= @time.strftime("%d/%b/%Y") %></span></div>
      <div style="font-size:10px; color:#6B7280; margin-top:4px;">Time &nbsp;<span style="color:#111827; font-weight:600;"><%= @time.strftime("%I:%M %p") %></span></div>
    </td>
  </tr>
</table>


        <div>
          <table class="custom-table">
            <thead class="t_bg">
              <tr>
                <th class="text-center">ID</th>
                <th class="text-center">Title</th>
                <th class="text-center">Comment</th>
              </tr>
            </thead>
            <tbody>
              <% data.each_with_index do |it, index| %>
                <tr>
                  <td class="text-center" width="80"><%= it['id'] %></td>
                  <td class="text-center"><%= it['title'] %></td>
                  <td class="text-center"><%= it['comment'] %></td>
                </tr>
              <% end %>
            </tbody>
          </table>

      HTML
    },
    {
      title: "User Groups pdf for show",
      table_name: "user_groups",
      method_name: "show",
      extra_settings: {
        header: true,
        footer: true,
        page_size: "A4",
        orientation: "Portrait"
      }.to_json,
      content: <<~HTML
        <% @time = Time.zone.now %>
                <table style="width:100%; border-collapse:collapse; margin:4px 0 18px 0; border-bottom:1px solid #E5E7EB;">
  <tr>
    <td style="width:34%; vertical-align:middle; padding:10px 12px 12px 10px;"></td>
    <td style="width:32%; vertical-align:middle; text-align:center; padding:10px 8px;">
      <div style="font-size:17px; color:#111827; font-weight:600; letter-spacing:0.2px;">User Groups List</div>
    </td>
    <td style="width:34%; vertical-align:middle; text-align:right; padding:10px 4px 12px 8px;">
      <div style="font-size:10px; color:#6B7280;">Date &nbsp;<span style="color:#111827; font-weight:600;"><%= @time.strftime("%d/%b/%Y") %></span></div>
      <div style="font-size:10px; color:#6B7280; margin-top:4px;">Time &nbsp;<span style="color:#111827; font-weight:600;"><%= @time.strftime("%I:%M %p") %></span></div>
    </td>
  </tr>
</table>


        <div>
          <table class="custom-table">
            <thead class="t_bg">
              <tr>
                <th class="text-center">ID</th>
                <th class="text-center">Title</th>
                <th class="text-center">Comment</th>
              </tr>
            </thead>
            <tbody>
              <% data.each_with_index do |it, index| %>
                <tr>
                  <td class="text-center" width="80"><%= it['id'] %></td>
                  <td class="text-center"><%= it['title'] %></td>
                  <td class="text-center"><%= it['comment'] %></td>
                </tr>
              <% end %>
            </tbody>
          </table>

      HTML
    },
    {
      title: "Deal Types pdf for index",
      table_name: "deal_types",
      method_name: "index",
      extra_settings: {
        header: true,
        footer: true,
        page_size: "A4",
        orientation: "Portrait"
      }.to_json,
      content: <<~HTML
        <% @time = Time.zone.now %>
                <table style="width:100%; border-collapse:collapse; margin:4px 0 18px 0; border-bottom:1px solid #E5E7EB;">
  <tr>
    <td style="width:34%; vertical-align:middle; padding:10px 12px 12px 10px;"></td>
    <td style="width:32%; vertical-align:middle; text-align:center; padding:10px 8px;">
      <div style="font-size:17px; color:#111827; font-weight:600; letter-spacing:0.2px;">Deal Types List</div>
    </td>
    <td style="width:34%; vertical-align:middle; text-align:right; padding:10px 4px 12px 8px;">
      <div style="font-size:10px; color:#6B7280;">Date &nbsp;<span style="color:#111827; font-weight:600;"><%= @time.strftime("%d/%b/%Y") %></span></div>
      <div style="font-size:10px; color:#6B7280; margin-top:4px;">Time &nbsp;<span style="color:#111827; font-weight:600;"><%= @time.strftime("%I:%M %p") %></span></div>
    </td>
  </tr>
</table>


        <div>
          <table class="custom-table">
            <thead class="t_bg">
              <tr>
                <th class="text-center">ID</th>
                <th class="text-center">Code</th>
                <th class="text-center">Title</th>
                <th class="text-center">Comment</th>
              </tr>
            </thead>
            <tbody>
              <% data.each_with_index do |it, index| %>
                <tr>
                  <td class="text-center" width="80"><%= it['id'] %></td>
                  <td class="text-center" width="100"><%= it['code'] %></td>
                  <td class="text-center"><%= it['title'] %></td>
                  <td class="text-center"><%= it['comment'] %></td>
                </tr>
              <% end %>
            </tbody>
          </table>

      HTML
    },
    {
      title: "Task Types pdf for index",
      table_name: "task_types",
      method_name: "index",
      extra_settings: {
        header: true,
        footer: true,
        page_size: "A4",
        orientation: "Portrait"
      }.to_json,
      content: <<~HTML
        <% @time = Time.zone.now %>
                <table style="width:100%; border-collapse:collapse; margin:4px 0 18px 0; border-bottom:1px solid #E5E7EB;">
  <tr>
    <td style="width:34%; vertical-align:middle; padding:10px 12px 12px 10px;"></td>
    <td style="width:32%; vertical-align:middle; text-align:center; padding:10px 8px;">
      <div style="font-size:17px; color:#111827; font-weight:600; letter-spacing:0.2px;">Task Types List</div>
    </td>
    <td style="width:34%; vertical-align:middle; text-align:right; padding:10px 4px 12px 8px;">
      <div style="font-size:10px; color:#6B7280;">Date &nbsp;<span style="color:#111827; font-weight:600;"><%= @time.strftime("%d/%b/%Y") %></span></div>
      <div style="font-size:10px; color:#6B7280; margin-top:4px;">Time &nbsp;<span style="color:#111827; font-weight:600;"><%= @time.strftime("%I:%M %p") %></span></div>
    </td>
  </tr>
</table>


        <div>
          <table class="custom-table">
            <thead class="t_bg">
              <tr>
                <th class="text-center">ID</th>
                <th class="text-center">Code</th>
                <th class="text-center">Title</th>
                <th class="text-center">Comment</th>
              </tr>
            </thead>
            <tbody>
              <% data.each_with_index do |it, index| %>
                <tr>
                  <td class="text-center" width="80"><%= it['id'] %></td>
                  <td class="text-center" width="100"><%= it['code'] %></td>
                  <td class="text-center"><%= it['title'] %></td>
                  <td class="text-center"><%= it['comment'] %></td>
                </tr>
              <% end %>
            </tbody>
          </table>

      HTML
    },
    {
      title: "Deal Types pdf for show",
      table_name: "deal_types",
      method_name: "show",
      extra_settings: {
        header: true,
        footer: true,
        page_size: "A4",
        orientation: "Portrait"
      }.to_json,
      content: <<~HTML
        <% @time = Time.zone.now %>
                <table style="width:100%; border-collapse:collapse; margin:4px 0 18px 0; border-bottom:1px solid #E5E7EB;">
  <tr>
    <td style="width:34%; vertical-align:middle; padding:10px 12px 12px 10px;"></td>
    <td style="width:32%; vertical-align:middle; text-align:center; padding:10px 8px;">
      <div style="font-size:17px; color:#111827; font-weight:600; letter-spacing:0.2px;">Deal Types List</div>
    </td>
    <td style="width:34%; vertical-align:middle; text-align:right; padding:10px 4px 12px 8px;">
      <div style="font-size:10px; color:#6B7280;">Date &nbsp;<span style="color:#111827; font-weight:600;"><%= @time.strftime("%d/%b/%Y") %></span></div>
      <div style="font-size:10px; color:#6B7280; margin-top:4px;">Time &nbsp;<span style="color:#111827; font-weight:600;"><%= @time.strftime("%I:%M %p") %></span></div>
    </td>
  </tr>
</table>


        <div>
          <table class="custom-table">
            <thead class="t_bg">
              <tr>
                <th class="text-center">ID</th>
                <th class="text-center">Code</th>
                <th class="text-center">Title</th>
                <th class="text-center">Comment</th>
              </tr>
            </thead>
            <tbody>
              <% data.each_with_index do |it, index| %>
                <tr>
                  <td class="text-center" width="80"><%= it['id'] %></td>
                  <td class="text-center" width="100"><%= it['code'] %></td>
                  <td class="text-center"><%= it['title'] %></td>
                  <td class="text-center"><%= it['comment'] %></td>
                </tr>
              <% end %>
            </tbody>
          </table>

      HTML
    },
    {
      title: "Task Types pdf for show",
      table_name: "task_types",
      method_name: "show",
      extra_settings: {
        header: true,
        footer: true,
        page_size: "A4",
        orientation: "Portrait"
      }.to_json,
      content: <<~HTML
        <% @time = Time.zone.now %>
                <table style="width:100%; border-collapse:collapse; margin:4px 0 18px 0; border-bottom:1px solid #E5E7EB;">
  <tr>
    <td style="width:34%; vertical-align:middle; padding:10px 12px 12px 10px;"></td>
    <td style="width:32%; vertical-align:middle; text-align:center; padding:10px 8px;">
      <div style="font-size:17px; color:#111827; font-weight:600; letter-spacing:0.2px;">Task Types List</div>
    </td>
    <td style="width:34%; vertical-align:middle; text-align:right; padding:10px 4px 12px 8px;">
      <div style="font-size:10px; color:#6B7280;">Date &nbsp;<span style="color:#111827; font-weight:600;"><%= @time.strftime("%d/%b/%Y") %></span></div>
      <div style="font-size:10px; color:#6B7280; margin-top:4px;">Time &nbsp;<span style="color:#111827; font-weight:600;"><%= @time.strftime("%I:%M %p") %></span></div>
    </td>
  </tr>
</table>


        <div>
          <table class="custom-table">
            <thead class="t_bg">
              <tr>
                <th class="text-center">ID</th>
                <th class="text-center">Code</th>
                <th class="text-center">Title</th>
                <th class="text-center">Comment</th>
              </tr>
            </thead>
            <tbody>
              <% data.each_with_index do |it, index| %>
                <tr>
                  <td class="text-center" width="80"><%= it['id'] %></td>
                  <td class="text-center" width="100"><%= it['code'] %></td>
                  <td class="text-center"><%= it['title'] %></td>
                  <td class="text-center"><%= it['comment'] %></td>
                </tr>
              <% end %>
            </tbody>
          </table>

      HTML
    },
    {
      title: "Lead Projects pdf for index",
      table_name: "lead_projects",
      method_name: "index",
      extra_settings: {
        header: true,
        footer: true,
        page_size: "A4",
        orientation: "Portrait"
      }.to_json,
      content: <<~HTML
        <% @time = Time.zone.now %>
                <table style="width:100%; border-collapse:collapse; margin:4px 0 18px 0; border-bottom:1px solid #E5E7EB;">
  <tr>
    <td style="width:34%; vertical-align:middle; padding:10px 12px 12px 10px;"></td>
    <td style="width:32%; vertical-align:middle; text-align:center; padding:10px 8px;">
      <div style="font-size:17px; color:#111827; font-weight:600; letter-spacing:0.2px;">Lead Projects List</div>
    </td>
    <td style="width:34%; vertical-align:middle; text-align:right; padding:10px 4px 12px 8px;">
      <div style="font-size:10px; color:#6B7280;">Date &nbsp;<span style="color:#111827; font-weight:600;"><%= @time.strftime("%d/%b/%Y") %></span></div>
      <div style="font-size:10px; color:#6B7280; margin-top:4px;">Time &nbsp;<span style="color:#111827; font-weight:600;"><%= @time.strftime("%I:%M %p") %></span></div>
    </td>
  </tr>
</table>


        <div>
          <table class="custom-table">
            <thead class="t_bg">
              <tr>
                <th class="text-center">ID</th>
                <th class="text-center">Code</th>
                <th class="text-center">Title</th>
                <th class="text-center">Comment</th>
              </tr>
            </thead>
            <tbody>
              <% data.each_with_index do |it, index| %>
                <tr>
                  <td class="text-center" width="80"><%= it['id'] %></td>
                  <td class="text-center" width="100"><%= it['code'] %></td>
                  <td class="text-center"><%= it['title'] %></td>
                  <td class="text-center"><%= it['comment'] %></td>
                </tr>
              <% end %>
            </tbody>
          </table>

      HTML
    },
    {
      title: "Lead Projects pdf for show",
      table_name: "lead_projects",
      method_name: "show",
      extra_settings: {
        header: true,
        footer: true,
        page_size: "A4",
        orientation: "Portrait"
      }.to_json,
      content: <<~HTML
        <% @time = Time.zone.now %>
                <table style="width:100%; border-collapse:collapse; margin:4px 0 18px 0; border-bottom:1px solid #E5E7EB;">
  <tr>
    <td style="width:34%; vertical-align:middle; padding:10px 12px 12px 10px;"></td>
    <td style="width:32%; vertical-align:middle; text-align:center; padding:10px 8px;">
      <div style="font-size:17px; color:#111827; font-weight:600; letter-spacing:0.2px;">Lead Projects List</div>
    </td>
    <td style="width:34%; vertical-align:middle; text-align:right; padding:10px 4px 12px 8px;">
      <div style="font-size:10px; color:#6B7280;">Date &nbsp;<span style="color:#111827; font-weight:600;"><%= @time.strftime("%d/%b/%Y") %></span></div>
      <div style="font-size:10px; color:#6B7280; margin-top:4px;">Time &nbsp;<span style="color:#111827; font-weight:600;"><%= @time.strftime("%I:%M %p") %></span></div>
    </td>
  </tr>
</table>


        <div>
          <table class="custom-table">
            <thead class="t_bg">
              <tr>
                <th class="text-center">ID</th>
                <th class="text-center">Code</th>
                <th class="text-center">Title</th>
                <th class="text-center">Comment</th>
              </tr>
            </thead>
            <tbody>
              <% data.each_with_index do |it, index| %>
                <tr>
                  <td class="text-center" width="80"><%= it['id'] %></td>
                  <td class="text-center" width="100"><%= it['code'] %></td>
                  <td class="text-center"><%= it['title'] %></td>
                  <td class="text-center"><%= it['comment'] %></td>
                </tr>
              <% end %>
            </tbody>
          </table>

      HTML
    },
    {
      title: "Lead Statuses pdf for index",
      table_name: "lead_statuses",
      method_name: "index",
      extra_settings: {
        header: true,
        footer: true,
        page_size: "A4",
        orientation: "Portrait"
      }.to_json,
      content: <<~HTML
        <% @time = Time.zone.now %>
                <table style="width:100%; border-collapse:collapse; margin:4px 0 18px 0; border-bottom:1px solid #E5E7EB;">
  <tr>
    <td style="width:34%; vertical-align:middle; padding:10px 12px 12px 10px;"></td>
    <td style="width:32%; vertical-align:middle; text-align:center; padding:10px 8px;">
      <div style="font-size:17px; color:#111827; font-weight:600; letter-spacing:0.2px;">Lead Statuses List</div>
    </td>
    <td style="width:34%; vertical-align:middle; text-align:right; padding:10px 4px 12px 8px;">
      <div style="font-size:10px; color:#6B7280;">Date &nbsp;<span style="color:#111827; font-weight:600;"><%= @time.strftime("%d/%b/%Y") %></span></div>
      <div style="font-size:10px; color:#6B7280; margin-top:4px;">Time &nbsp;<span style="color:#111827; font-weight:600;"><%= @time.strftime("%I:%M %p") %></span></div>
    </td>
  </tr>
</table>


        <div>
          <table class="custom-table">
            <thead class="t_bg">
              <tr>
                <th class="text-center">ID</th>
                <th class="text-center">Code</th>
                <th class="text-center">Title</th>
                <th class="text-center">Comment</th>
              </tr>
            </thead>
            <tbody>
              <% data.each_with_index do |it, index| %>
                <tr>
                  <td class="text-center" width="80"><%= it['id'] %></td>
                  <td class="text-center" width="100"><%= it['code'] %></td>
                  <td class="text-center"><%= it['title'] %></td>
                  <td class="text-center"><%= it['comment'] %></td>
                </tr>
              <% end %>
            </tbody>
          </table>

      HTML
    },
    {
      title: "Lead Statuses pdf for show",
      table_name: "lead_statuses",
      method_name: "show",
      extra_settings: {
        header: true,
        footer: true,
        page_size: "A4",
        orientation: "Portrait"
      }.to_json,
      content: <<~HTML
        <% @time = Time.zone.now %>
                <table style="width:100%; border-collapse:collapse; margin:4px 0 18px 0; border-bottom:1px solid #E5E7EB;">
  <tr>
    <td style="width:34%; vertical-align:middle; padding:10px 12px 12px 10px;"></td>
    <td style="width:32%; vertical-align:middle; text-align:center; padding:10px 8px;">
      <div style="font-size:17px; color:#111827; font-weight:600; letter-spacing:0.2px;">Lead Statuses List</div>
    </td>
    <td style="width:34%; vertical-align:middle; text-align:right; padding:10px 4px 12px 8px;">
      <div style="font-size:10px; color:#6B7280;">Date &nbsp;<span style="color:#111827; font-weight:600;"><%= @time.strftime("%d/%b/%Y") %></span></div>
      <div style="font-size:10px; color:#6B7280; margin-top:4px;">Time &nbsp;<span style="color:#111827; font-weight:600;"><%= @time.strftime("%I:%M %p") %></span></div>
    </td>
  </tr>
</table>


        <div>
          <table class="custom-table">
            <thead class="t_bg">
              <tr>
                <th class="text-center">ID</th>
                <th class="text-center">Code</th>
                <th class="text-center">Title</th>
                <th class="text-center">Comment</th>
              </tr>
            </thead>
            <tbody>
              <% data.each_with_index do |it, index| %>
                <tr>
                  <td class="text-center" width="80"><%= it['id'] %></td>
                  <td class="text-center" width="100"><%= it['code'] %></td>
                  <td class="text-center"><%= it['title'] %></td>
                  <td class="text-center"><%= it['comment'] %></td>
                </tr>
              <% end %>
            </tbody>
          </table>

      HTML
    },
    {
      title: "Lead Sources pdf for index",
      table_name: "lead_sources",
      method_name: "index",
      extra_settings: {
        header: true,
        footer: true,
        page_size: "A4",
        orientation: "Portrait"
      }.to_json,
      content: <<~HTML
        <% @time = Time.zone.now %>
                <table style="width:100%; border-collapse:collapse; margin:4px 0 18px 0; border-bottom:1px solid #E5E7EB;">
  <tr>
    <td style="width:34%; vertical-align:middle; padding:10px 12px 12px 10px;"></td>
    <td style="width:32%; vertical-align:middle; text-align:center; padding:10px 8px;">
      <div style="font-size:17px; color:#111827; font-weight:600; letter-spacing:0.2px;">Lead Sources List</div>
    </td>
    <td style="width:34%; vertical-align:middle; text-align:right; padding:10px 4px 12px 8px;">
      <div style="font-size:10px; color:#6B7280;">Date &nbsp;<span style="color:#111827; font-weight:600;"><%= @time.strftime("%d/%b/%Y") %></span></div>
      <div style="font-size:10px; color:#6B7280; margin-top:4px;">Time &nbsp;<span style="color:#111827; font-weight:600;"><%= @time.strftime("%I:%M %p") %></span></div>
    </td>
  </tr>
</table>


        <div>
          <table class="custom-table">
            <thead class="t_bg">
              <tr>
                <th class="text-center">ID</th>
                <th class="text-center">Code</th>
                <th class="text-center">Title</th>
                <th class="text-center">Comment</th>
              </tr>
            </thead>
            <tbody>
              <% data.each_with_index do |it, index| %>
                <tr>
                  <td class="text-center" width="80"><%= it['id'] %></td>
                  <td class="text-center" width="100"><%= it['code'] %></td>
                  <td class="text-center"><%= it['title'] %></td>
                  <td class="text-center"><%= it['comment'] %></td>
                </tr>
              <% end %>
            </tbody>
          </table>

      HTML
    },
    {
      title: "Lead Sources pdf for show",
      table_name: "lead_sources",
      method_name: "show",
      extra_settings: {
        header: true,
        footer: true,
        page_size: "A4",
        orientation: "Portrait"
      }.to_json,
      content: <<~HTML
        <% @time = Time.zone.now %>
                <table style="width:100%; border-collapse:collapse; margin:4px 0 18px 0; border-bottom:1px solid #E5E7EB;">
  <tr>
    <td style="width:34%; vertical-align:middle; padding:10px 12px 12px 10px;"></td>
    <td style="width:32%; vertical-align:middle; text-align:center; padding:10px 8px;">
      <div style="font-size:17px; color:#111827; font-weight:600; letter-spacing:0.2px;">Lead Sources List</div>
    </td>
    <td style="width:34%; vertical-align:middle; text-align:right; padding:10px 4px 12px 8px;">
      <div style="font-size:10px; color:#6B7280;">Date &nbsp;<span style="color:#111827; font-weight:600;"><%= @time.strftime("%d/%b/%Y") %></span></div>
      <div style="font-size:10px; color:#6B7280; margin-top:4px;">Time &nbsp;<span style="color:#111827; font-weight:600;"><%= @time.strftime("%I:%M %p") %></span></div>
    </td>
  </tr>
</table>


        <div>
          <table class="custom-table">
            <thead class="t_bg">
              <tr>
                <th class="text-center">ID</th>
                <th class="text-center">Code</th>
                <th class="text-center">Title</th>
                <th class="text-center">Comment</th>
              </tr>
            </thead>
            <tbody>
              <% data.each_with_index do |it, index| %>
                <tr>
                  <td class="text-center" width="80"><%= it['id'] %></td>
                  <td class="text-center" width="100"><%= it['code'] %></td>
                  <td class="text-center"><%= it['title'] %></td>
                  <td class="text-center"><%= it['comment'] %></td>
                </tr>
              <% end %>
            </tbody>
          </table>

      HTML
    },
    {
      title: "Client Statuses pdf for index",
      table_name: "client_statuses",
      method_name: "index",
      extra_settings: {
        header: true,
        footer: true,
        page_size: "A4",
        orientation: "Portrait"
      }.to_json,
      content: <<~HTML
        <% @time = Time.zone.now %>
                <table style="width:100%; border-collapse:collapse; margin:4px 0 18px 0; border-bottom:1px solid #E5E7EB;">
  <tr>
    <td style="width:34%; vertical-align:middle; padding:10px 12px 12px 10px;"></td>
    <td style="width:32%; vertical-align:middle; text-align:center; padding:10px 8px;">
      <div style="font-size:17px; color:#111827; font-weight:600; letter-spacing:0.2px;">Client Statuses List</div>
    </td>
    <td style="width:34%; vertical-align:middle; text-align:right; padding:10px 4px 12px 8px;">
      <div style="font-size:10px; color:#6B7280;">Date &nbsp;<span style="color:#111827; font-weight:600;"><%= @time.strftime("%d/%b/%Y") %></span></div>
      <div style="font-size:10px; color:#6B7280; margin-top:4px;">Time &nbsp;<span style="color:#111827; font-weight:600;"><%= @time.strftime("%I:%M %p") %></span></div>
    </td>
  </tr>
</table>


        <div>
          <table class="custom-table">
            <thead class="t_bg">
              <tr>
                <th class="text-center">ID</th>
                <th class="text-center">Code</th>
                <th class="text-center">Title</th>
                <th class="text-center">Comment</th>
              </tr>
            </thead>
            <tbody>
              <% data.each_with_index do |it, index| %>
                <tr>
                  <td class="text-center" width="80"><%= it['id'] %></td>
                  <td class="text-center" width="100"><%= it['code'] %></td>
                  <td class="text-center"><%= it['title'] %></td>
                  <td class="text-center"><%= it['comment'] %></td>
                </tr>
              <% end %>
            </tbody>
          </table>

      HTML
    },
    {
      title: "Client Statuses pdf for show",
      table_name: "client_statuses",
      method_name: "show",
      extra_settings: {
        header: true,
        footer: true,
        page_size: "A4",
        orientation: "Portrait"
      }.to_json,
      content: <<~HTML
        <% @time = Time.zone.now %>
                <table style="width:100%; border-collapse:collapse; margin:4px 0 18px 0; border-bottom:1px solid #E5E7EB;">
  <tr>
    <td style="width:34%; vertical-align:middle; padding:10px 12px 12px 10px;"></td>
    <td style="width:32%; vertical-align:middle; text-align:center; padding:10px 8px;">
      <div style="font-size:17px; color:#111827; font-weight:600; letter-spacing:0.2px;">Client Statuses List</div>
    </td>
    <td style="width:34%; vertical-align:middle; text-align:right; padding:10px 4px 12px 8px;">
      <div style="font-size:10px; color:#6B7280;">Date &nbsp;<span style="color:#111827; font-weight:600;"><%= @time.strftime("%d/%b/%Y") %></span></div>
      <div style="font-size:10px; color:#6B7280; margin-top:4px;">Time &nbsp;<span style="color:#111827; font-weight:600;"><%= @time.strftime("%I:%M %p") %></span></div>
    </td>
  </tr>
</table>


        <div>
          <table class="custom-table">
            <thead class="t_bg">
              <tr>
                <th class="text-center">ID</th>
                <th class="text-center">Code</th>
                <th class="text-center">Title</th>
                <th class="text-center">Comment</th>
              </tr>
            </thead>
            <tbody>
              <% data.each_with_index do |it, index| %>
                <tr>
                  <td class="text-center" width="80"><%= it['id'] %></td>
                  <td class="text-center" width="100"><%= it['code'] %></td>
                  <td class="text-center"><%= it['title'] %></td>
                  <td class="text-center"><%= it['comment'] %></td>
                </tr>
              <% end %>
            </tbody>
          </table>

      HTML
    },
    {
      title: "Leads pdf for index",
      table_name: "leads",
      method_name: "index",
      extra_settings: {
        header: true,
        footer: true,
        page_size: "A4",
        orientation: "Portrait"
      }.to_json,
      content: <<~HTML
        <% @time = Time.zone.now %>
                <table style="width:100%; border-collapse:collapse; margin:4px 0 18px 0; border-bottom:1px solid #E5E7EB;">
  <tr>
    <td style="width:34%; vertical-align:middle; padding:10px 12px 12px 10px;"></td>
    <td style="width:32%; vertical-align:middle; text-align:center; padding:10px 8px;">
      <div style="font-size:17px; color:#111827; font-weight:600; letter-spacing:0.2px;">Leads List</div>
    </td>
    <td style="width:34%; vertical-align:middle; text-align:right; padding:10px 4px 12px 8px;">
      <div style="font-size:10px; color:#6B7280;">Date &nbsp;<span style="color:#111827; font-weight:600;"><%= @time.strftime("%d/%b/%Y") %></span></div>
      <div style="font-size:10px; color:#6B7280; margin-top:4px;">Time &nbsp;<span style="color:#111827; font-weight:600;"><%= @time.strftime("%I:%M %p") %></span></div>
    </td>
  </tr>
</table>


        <div>
          <table class="custom-table">
            <thead class="t_bg">
              <tr>
                <th class="text-center">ID</th>
                <th class="text-center">Code</th>
                <th class="text-center">Name</th>
                <th class="text-center">CNIC</th>
                <th class="text-center">Deal Type</th>
                <th class="text-center">Lead Project</th>
                <th class="text-center">Lead Status</th>
                <th class="text-center">Client Status</th>
                <th class="text-center">Lead Source</th>
                <th class="text-center">Occupation</th>
              </tr>
            </thead>
            <tbody>
              <% data.each_with_index do |it, index| %>
                <tr>
                  <td class="text-center" width="80"><%= it['id'] %></td>
                  <td class="text-center" width="100"><%= it['code'] %></td>
                  <td class="text-center"><%= it['name'] %></td>
                  <td class="text-center"><%= it['cnic'] %></td>
                  <td class="text-center"><%= it['deal_type'] %></td>
                  <td class="text-center"><%= it['lead_project'] %></td>
                  <td class="text-center"><%= it['lead_status'] %></td>
                  <td class="text-center"><%= it['client_status'] %></td>
                  <td class="text-center"><%= it['lead_source'] %></td>
                  <td class="text-center"><%= it['occupation'] %></td>
                </tr>
              <% end %>
            </tbody>
          </table>

      HTML
    },
    {
      title: "Leads pdf for show",
      table_name: "leads",
      method_name: "show",
      extra_settings: {
        header: true,
        footer: true,
        page_size: "A4",
        orientation: "Portrait"
      }.to_json,
      content: <<~HTML
        <% @time = Time.zone.now %>
                <table style="width:100%; border-collapse:collapse; margin:4px 0 18px 0; border-bottom:1px solid #E5E7EB;">
  <tr>
    <td style="width:34%; vertical-align:middle; padding:10px 12px 12px 10px;"></td>
    <td style="width:32%; vertical-align:middle; text-align:center; padding:10px 8px;">
      <div style="font-size:17px; color:#111827; font-weight:600; letter-spacing:0.2px;">Leads List</div>
    </td>
    <td style="width:34%; vertical-align:middle; text-align:right; padding:10px 4px 12px 8px;">
      <div style="font-size:10px; color:#6B7280;">Date &nbsp;<span style="color:#111827; font-weight:600;"><%= @time.strftime("%d/%b/%Y") %></span></div>
      <div style="font-size:10px; color:#6B7280; margin-top:4px;">Time &nbsp;<span style="color:#111827; font-weight:600;"><%= @time.strftime("%I:%M %p") %></span></div>
    </td>
  </tr>
</table>


        <div>
          <table class="custom-table">
            <thead class="t_bg">
              <tr>
                <th class="text-center">ID</th>
                <th class="text-center">Code</th>
                <th class="text-center">Name</th>
                <th class="text-center">CNIC</th>
                <th class="text-center">Deal Type</th>
                <th class="text-center">Lead Project</th>
                <th class="text-center">Lead Status</th>
                <th class="text-center">Client Status</th>
                <th class="text-center">Lead Source</th>
                <th class="text-center">Occupation</th>
              </tr>
            </thead>
            <tbody>
              <% data.each_with_index do |it, index| %>
                <tr>
                  <td class="text-center" width="80"><%= it['id'] %></td>
                  <td class="text-center" width="100"><%= it['code'] %></td>
                  <td class="text-center"><%= it['name'] %></td>
                  <td class="text-center"><%= it['cnic'] %></td>
                  <td class="text-center"><%= it['deal_type'] %></td>
                  <td class="text-center"><%= it['lead_project'] %></td>
                  <td class="text-center"><%= it['lead_status'] %></td>
                  <td class="text-center"><%= it['client_status'] %></td>
                  <td class="text-center"><%= it['lead_source'] %></td>
                  <td class="text-center"><%= it['occupation'] %></td>
                </tr>
              <% end %>
            </tbody>
          </table>

      HTML
    },
    {
      title: "item type pdf for index",
      table_name: "item_types",
      method_name: "index",
      extra_settings: {
        header: true,
        footer: true,
        page_size: "A4",
        orientation: "Portrait"
      }.to_json,
      content: <<~HTML
        <% @time = Time.zone.now %>
                <table style="width:100%; border-collapse:collapse; margin:4px 0 18px 0; border-bottom:1px solid #E5E7EB;">
  <tr>
    <td style="width:34%; vertical-align:middle; padding:10px 12px 12px 10px;"></td>
    <td style="width:32%; vertical-align:middle; text-align:center; padding:10px 8px;">
      <div style="font-size:17px; color:#111827; font-weight:600; letter-spacing:0.2px;">Item Types List</div>
    </td>
    <td style="width:34%; vertical-align:middle; text-align:right; padding:10px 4px 12px 8px;">
      <div style="font-size:10px; color:#6B7280;">Date &nbsp;<span style="color:#111827; font-weight:600;"><%= @time.strftime("%d/%b/%Y") %></span></div>
      <div style="font-size:10px; color:#6B7280; margin-top:4px;">Time &nbsp;<span style="color:#111827; font-weight:600;"><%= @time.strftime("%I:%M %p") %></span></div>
    </td>
  </tr>
</table>


        <div>
          <table class="custom-table">
            <thead class="t_bg">
              <tr>
                <th class="text-center">ID</th>
                <th class="text-center">Code</th>
                <th class="text-center">Title</th>
                <th class="text-center">Comment</th>
              </tr>
            </thead>
            <tbody>
              <% data.each_with_index do |it, index| %>
                <tr>
                  <td class="text-center" width="80"><%= it['id'] %></td>
                  <td class="text-center" width="100"><%= it['code'] %></td>
                  <td class="text-center"><%= it['title'] %></td>
                  <td class="text-center"><%= it['comment'] %></td>
                </tr>
              <% end %>
            </tbody>
          </table>

      HTML

    },
    {
      title: "item type pdf for show",
      table_name: "item_types",
      method_name: "show",
      extra_settings: {
        header: true,
        footer: true,
        page_size: "A4",
        orientation: "Portrait"
      }.to_json,
      content: <<~HTML
        <% @time = Time.zone.now %>
                <table style="width:100%; border-collapse:collapse; margin:4px 0 18px 0; border-bottom:1px solid #E5E7EB;">
  <tr>
    <td style="width:34%; vertical-align:middle; padding:10px 12px 12px 10px;"></td>
    <td style="width:32%; vertical-align:middle; text-align:center; padding:10px 8px;">
      <div style="font-size:17px; color:#111827; font-weight:600; letter-spacing:0.2px;">Item Types List</div>
    </td>
    <td style="width:34%; vertical-align:middle; text-align:right; padding:10px 4px 12px 8px;">
      <div style="font-size:10px; color:#6B7280;">Date &nbsp;<span style="color:#111827; font-weight:600;"><%= @time.strftime("%d/%b/%Y") %></span></div>
      <div style="font-size:10px; color:#6B7280; margin-top:4px;">Time &nbsp;<span style="color:#111827; font-weight:600;"><%= @time.strftime("%I:%M %p") %></span></div>
    </td>
  </tr>
</table>


        <div>
          <table class="custom-table">
            <thead class="t_bg">
              <tr>
                <th class="text-center">ID</th>
                <th class="text-center">Code</th>
                <th class="text-center">Title</th>
                <th class="text-center">Comment</th>
              </tr>
            </thead>
            <tbody>
              <% data.each_with_index do |it, index| %>
                <tr>
                  <td class="text-center" width="80"><%= it['id'] %></td>
                  <td class="text-center" width="100"><%= it['code'] %></td>
                  <td class="text-center"><%= it['title'] %></td>
                  <td class="text-center"><%= it['comment'] %></td>
                </tr>
              <% end %>
            </tbody>
          </table>

      HTML

    },
    {
      title: "Product Pdf Index",
      table_name: "products",
      method_name: "index",
      extra_settings: {
        header: true,
        footer: true,
        page_size: "A4",
        orientation: "Portrait"
      }.to_json,
      content: <<~HTML
        <% @time = Time.zone.now %>
            <% @time = Time.zone.now %>
        <table style="width:100%; border-collapse:collapse; margin:4px 0 18px 0; border-bottom:1px solid #E5E7EB;">
  <tr>
    <td style="width:34%; vertical-align:middle; padding:10px 12px 12px 10px;"></td>
    <td style="width:32%; vertical-align:middle; text-align:center; padding:10px 8px;">
      <div style="font-size:17px; color:#111827; font-weight:600; letter-spacing:0.2px;">Products Details</div>
    </td>
    <td style="width:34%; vertical-align:middle; text-align:right; padding:10px 4px 12px 8px;">
      <div style="font-size:10px; color:#6B7280;">Date &nbsp;<span style="color:#111827; font-weight:600;"><%= @time.strftime("%d/%b/%Y") %></span></div>
      <div style="font-size:10px; color:#6B7280; margin-top:4px;">Time &nbsp;<span style="color:#111827; font-weight:600;"><%= @time.strftime("%I:%M %p") %></span></div>
    </td>
  </tr>
</table>

        <div>
          <table class="custom-table">
        <thead class="t_bg">
          <th>Item Type</th>
          <th>Code</th>
          <th>Title</th>
          <th>Pdt-ctgy</th>
          <th>Pdt-sub-ctgy</th>
          <th>Stock</th>
          <th>Cost</th>
          <th>Sale</th>
          <th>Cost</th>
          <th>Sale</th>
          <% if @pos_setting_sys_type_downcase=="batha"%>
          <th>Raw Product</th>
          <%end%>
          <th>GST</th>
          <th>VAT</th>
          <th>HST</th>
          <th>PST</th>
          <th>QST</th>
        </thead>

        <tbody>
          <% data.each do |product| %>
          <tr>
            <td class="urdu-font"><%= product["item_type_id"] ? ItemType.find_by(id: product["item_type_id"])&.title : 'nil' %></td>
            <td><%= product["code"] || 'nil' %></td>
            <td class="urdu-font"><%= product["title"] || 'nil' %></td>
            <td class="urdu-font"><%= ProductCategory.find_by(id: product["product_category_id"])&.title || 'nil' %></td>
            <td class="urdu-font"><%= ProductSubCategory.find_by(id: product["product_sub_category_id"])&.title || 'nil' %></td>

            <% if current_user.superAdmin.company_type == "batamega" %>
              <td>
                <%= product["stock"] %> || 
                <%= product["size_1"] %>,<%= product["size_2"] %>,<%= product["size_3"] %>,<%= product["size_4"] %>,
                <%= product["size_5"] %>,<%= product["size_6"] %>,<%= product["size_7"] %>,<%= product["size_8"] %>,
                <%= product["size_9"] %>,<%= product["size_10"] %>,<%= product["size_11"] %>,<%= product["size_12"] %>,
                <%= product["size_13"] %>
              </td>
            <% else %>
              <td><%= number_with_delimiter(product["stock"].to_f.round(2)) %></td>
            <% end %>

            <td><%= number_with_delimiter(product["cost"].to_f.round(2)) %></td>
            <td><%= number_with_delimiter(product["sale"].to_f.round(2)) %></td>
            <td><%= number_with_delimiter((product["cost"].to_f * product["stock"].to_f).round(2)) %></td>
            <td><%= number_with_delimiter((product["sale"].to_f * product["stock"].to_f).round(2)) %></td>

            <% if @pos_setting_sys_type_downcase == "batha" %>
              <td><%= RawProduct.find_by(id: product["raw_product_id"])&.title || "" %></td>
            <% end %>

            <td><%= product["gst"] %></td>
            <td><%= product["vat"] %></td>
            <td><%= product["hst"] %></td>
            <td><%= product["pst"] %></td>
            <td><%= product["qst"] %></td>
          </tr>

          <%end%>
        </tbody>
      </table>

      HTML

    },
    {
      title: "Product Pdf show",
      table_name: "products",
      method_name: "show",
      extra_settings: {
        header: true,
        footer: true,
        page_size: "A4",
        orientation: "Portrait"
      }.to_json,
      content: <<~HTML
        <% @time = Time.zone.now %>
            <% @time = Time.zone.now %>
        <table style="width:100%; border-collapse:collapse; margin:4px 0 18px 0; border-bottom:1px solid #E5E7EB;">
  <tr>
    <td style="width:34%; vertical-align:middle; padding:10px 12px 12px 10px;"></td>
    <td style="width:32%; vertical-align:middle; text-align:center; padding:10px 8px;">
      <div style="font-size:17px; color:#111827; font-weight:600; letter-spacing:0.2px;">Products Details</div>
    </td>
    <td style="width:34%; vertical-align:middle; text-align:right; padding:10px 4px 12px 8px;">
      <div style="font-size:10px; color:#6B7280;">Date &nbsp;<span style="color:#111827; font-weight:600;"><%= @time.strftime("%d/%b/%Y") %></span></div>
      <div style="font-size:10px; color:#6B7280; margin-top:4px;">Time &nbsp;<span style="color:#111827; font-weight:600;"><%= @time.strftime("%I:%M %p") %></span></div>
    </td>
  </tr>
</table>

        <div>
          <table class="custom-table">
        <thead class="t_bg">
          <th>Item Type</th>
          <th>Code</th>
          <th>Title</th>
          <th>Pdt-ctgy</th>
          <th>Pdt-sub-ctgy</th>
          <th>Stock</th>
          <th>Cost</th>
          <th>Sale</th>
          <th>Cost</th>
          <th>Sale</th>
          <% if @pos_setting_sys_type_downcase=="batha"%>
          <th>Raw Product</th>
          <%end%>
          <th>GST</th>
          <th>VAT</th>
          <th>HST</th>
          <th>PST</th>
          <th>QST</th>
        </thead>

        <tbody>
          <% data.each do |product| %>
          <tr>
            <td class="urdu-font"><%= product["item_type_id"] ? ItemType.find_by(id: product["item_type_id"])&.title : 'nil' %></td>
            <td><%= product["code"] || 'nil' %></td>
            <td class="urdu-font"><%= product["title"] || 'nil' %></td>
            <td class="urdu-font"><%= ProductCategory.find_by(id: product["product_category_id"])&.title || 'nil' %></td>
            <td class="urdu-font"><%= ProductSubCategory.find_by(id: product["product_sub_category_id"])&.title || 'nil' %></td>

            <% if current_user.superAdmin.company_type == "batamega" %>
              <td>
                <%= product["stock"] %> || 
                <%= product["size_1"] %>,<%= product["size_2"] %>,<%= product["size_3"] %>,<%= product["size_4"] %>,
                <%= product["size_5"] %>,<%= product["size_6"] %>,<%= product["size_7"] %>,<%= product["size_8"] %>,
                <%= product["size_9"] %>,<%= product["size_10"] %>,<%= product["size_11"] %>,<%= product["size_12"] %>,
                <%= product["size_13"] %>
              </td>
            <% else %>
              <td><%= number_with_delimiter(product["stock"].to_f.round(2)) %></td>
            <% end %>

            <td><%= number_with_delimiter(product["cost"].to_f.round(2)) %></td>
            <td><%= number_with_delimiter(product["sale"].to_f.round(2)) %></td>
            <td><%= number_with_delimiter((product["cost"].to_f * product["stock"].to_f).round(2)) %></td>
            <td><%= number_with_delimiter((product["sale"].to_f * product["stock"].to_f).round(2)) %></td>

            <% if @pos_setting_sys_type_downcase == "batha" %>
              <td><%= RawProduct.find_by(id: product["raw_product_id"])&.title || "" %></td>
            <% end %>

            <td><%= product["gst"] %></td>
            <td><%= product["vat"] %></td>
            <td><%= product["hst"] %></td>
            <td><%= product["pst"] %></td>
            <td><%= product["qst"] %></td>
          </tr>

          <%end%>
        </tbody>
      </table>

      HTML

    },
    {
      title: "Product Pdf Barcode Index",
      table_name: "products",
      method_name: "barcode_index",
      extra_settings: {
        header: true,
        footer: true,
        page_size: "A4",
        orientation: "Portrait"
      }.to_json,
      content: <<~HTML
        <div >
            <table>
            <tbody>
                <%@str.each do |str| %>
                <tr class="lite-gray">
                <td colspan="2"> <h1 style="text-align: center; margin: 0;"><%= @pos_setting.display_name%></h1></td>
                </tr>
                <tr>
                    <td><h2><%= str.second rescue 'nil'%></h2></td>
                    <td><img width="150px" height="115px" class="figure" style=""src=<%="data:image/svg+xml;base64,"+str.last%> ></img></td>
                </tr>
                <tr class="lite-gray">
                    <td colspan="2"></td>
                </tr>
                <%end%>
            </tbody>
            </table>

        HTML
    },
    {
      title: "Product Pdf Barcode Show",
      table_name: "products",
      method_name: "barcode_show",
      extra_settings: {
        header: true,
        footer: true,
        page_size: "A4",
        orientation: "Portrait"
      }.to_json,
      content: <<~HTML
        <div >
            <table>
            <tbody>
                <%@str.each do |str| %>
                <tr class="lite-gray">
                <td colspan="2"> <h1 style="text-align: center; margin: 0;"><%= @pos_setting.display_name%></h1></td>
                </tr>
                <tr>
                    <td><h2><%= str.second rescue 'nil'%></h2></td>
                    <td><img width="150px" height="115px" class="figure" style=""src=<%="data:image/svg+xml;base64,"+str.last%> ></img></td>
                </tr>
                <tr class="lite-gray">
                    <td colspan="2"></td>
                </tr>
                <%end%>
            </tbody>
            </table>

        HTML
    },
    {
      title: "Items Pdf Index",
      table_name: "items",
      method_name: "index",
      extra_settings: {
        header: true,
        footer: true,
        page_size: "A4",
        orientation: "Portrait"
      }.to_json,
      content: <<~HTML
        <% @time = Time.zone.now %>
            <% @time = Time.zone.now %>
        <table style="width:100%; border-collapse:collapse; margin:4px 0 18px 0; border-bottom:1px solid #E5E7EB;">
  <tr>
    <td style="width:34%; vertical-align:middle; padding:10px 12px 12px 10px;"></td>
    <td style="width:32%; vertical-align:middle; text-align:center; padding:10px 8px;">
      <div style="font-size:17px; color:#111827; font-weight:600; letter-spacing:0.2px;">Products Details</div>
    </td>
    <td style="width:34%; vertical-align:middle; text-align:right; padding:10px 4px 12px 8px;">
      <div style="font-size:10px; color:#6B7280;">Date &nbsp;<span style="color:#111827; font-weight:600;"><%= @time.strftime("%d/%b/%Y") %></span></div>
      <div style="font-size:10px; color:#6B7280; margin-top:4px;">Time &nbsp;<span style="color:#111827; font-weight:600;"><%= @time.strftime("%I:%M %p") %></span></div>
    </td>
  </tr>
</table>

        <div>
          <table class="custom-table">
            <thead class="t_bg">
              <th>ID</th>
              <th>Item type</th>
              <th>Title</th>
              <th>Code</th>
              <th>Cost</th>
              <th>Sale</th>
              <th>Minimum</th>
              <th>Optimal</th>
              <th>Maximun</th>
              <th>Comment</th>
              <th>Status</th>
            </thead>
            <tbody>
            <% data.each do |item| %>
              <tr style="text-align: center;">
                <td><%= item["id"] %></td>
                <td><%= item.dig("item_type", "title") %></td>
                <td class="urdu-font"><%= item["title"] %></td>
                <td><%= item["code"] %></td>
                <td><%= number_with_delimiter(item["cost"].to_f.round(2)) %></td>
                <td><%= number_with_delimiter(item["sale"].to_f.round(2)) %></td>
                <td><%= number_with_delimiter(item["minimum"].to_f.round(2)) %></td>
                <td><%= item["optimal"] %></td>
                <td><%= number_with_delimiter(item["maximum"].to_f.round(2)) %></td>
                <td><%= item["comment"] %></td>
                <td><%= item["status"] %></td>
              </tr>
            <% end %>
            
            </tbody>
            </table>

      HTML

    },
    {
      title: "Items Pdf Show",
      table_name: "items",
      method_name: "show",
      extra_settings: {
        header: true,
        footer: true,
        page_size: "A4",
        orientation: "Portrait"
      }.to_json,
      content: <<~HTML
        <% @time = Time.zone.now %>
            <% @time = Time.zone.now %>
        <table style="width:100%; border-collapse:collapse; margin:4px 0 18px 0; border-bottom:1px solid #E5E7EB;">
  <tr>
    <td style="width:34%; vertical-align:middle; padding:10px 12px 12px 10px;"></td>
    <td style="width:32%; vertical-align:middle; text-align:center; padding:10px 8px;">
      <div style="font-size:17px; color:#111827; font-weight:600; letter-spacing:0.2px;">Products Details</div>
    </td>
    <td style="width:34%; vertical-align:middle; text-align:right; padding:10px 4px 12px 8px;">
      <div style="font-size:10px; color:#6B7280;">Date &nbsp;<span style="color:#111827; font-weight:600;"><%= @time.strftime("%d/%b/%Y") %></span></div>
      <div style="font-size:10px; color:#6B7280; margin-top:4px;">Time &nbsp;<span style="color:#111827; font-weight:600;"><%= @time.strftime("%I:%M %p") %></span></div>
    </td>
  </tr>
</table>

        <div>
          <table class="custom-table">
            <thead class="t_bg">
              <th>ID</th>
              <th>Item type</th>
              <th>Title</th>
              <th>Code</th>
              <th>Cost</th>
              <th>Sale</th>
              <th>Minimum</th>
              <th>Optimal</th>
              <th>Maximun</th>
              <th>Comment</th>
              <th>Status</th>
            </thead>
            <tbody>
            <% data.each do |item| %>
              <tr style="text-align: center;">
                <td><%= item["id"] %></td>
                <td><%= item.dig("item_type", "title") %></td>
                <td class="urdu-font"><%= item["title"] %></td>
                <td><%= item["code"] %></td>
                <td><%= number_with_delimiter(item["cost"].to_f.round(2)) %></td>
                <td><%= number_with_delimiter(item["sale"].to_f.round(2)) %></td>
                <td><%= number_with_delimiter(item["minimum"].to_f.round(2)) %></td>
                <td><%= item["optimal"] %></td>
                <td><%= number_with_delimiter(item["maximum"].to_f.round(2)) %></td>
                <td><%= item["comment"] %></td>
                <td><%= item["status"] %></td>
              </tr>
            <% end %>
            
            </tbody>
            </table>

      HTML

    },
    {
      title: "Countries pdf for index",
      table_name: "countries",
      method_name: "index",
      extra_settings: {
        header: true,
        footer: true,
        page_size: "A4",
        orientation: "Portrait"
      }.to_json,
      content: <<~HTML
        <% @time = Time.zone.now %>
                <table style="width:100%; border-collapse:collapse; margin:4px 0 18px 0; border-bottom:1px solid #E5E7EB;">
  <tr>
    <td style="width:34%; vertical-align:middle; padding:10px 12px 12px 10px;"></td>
    <td style="width:32%; vertical-align:middle; text-align:center; padding:10px 8px;">
      <div style="font-size:17px; color:#111827; font-weight:600; letter-spacing:0.2px;">Countries List</div>
    </td>
    <td style="width:34%; vertical-align:middle; text-align:right; padding:10px 4px 12px 8px;">
      <div style="font-size:10px; color:#6B7280;">Date &nbsp;<span style="color:#111827; font-weight:600;"><%= @time.strftime("%d/%b/%Y") %></span></div>
      <div style="font-size:10px; color:#6B7280; margin-top:4px;">Time &nbsp;<span style="color:#111827; font-weight:600;"><%= @time.strftime("%I:%M %p") %></span></div>
    </td>
  </tr>
</table>


        <div>
          <table class="custom-table">
            <thead class="t_bg">
              <tr>
                <th class="text-center">ID</th>
                <th class="text-center">Code</th>
                <th class="text-center">Title</th>
                <th class="text-center">Comment</th>
              </tr>
            </thead>
            <tbody>
              <% data.each_with_index do |it, index| %>
                <tr>
                  <td class="text-center" width="80"><%= it['id'] %></td>
                  <td class="text-center" width="100"><%= it['code'] %></td>
                  <td class="text-center"><%= it['title'] %></td>
                  <td class="text-center"><%= it['comment'] %></td>
                </tr>
              <% end %>
            </tbody>
          </table>

      HTML

    },
    {
      title: "Countries pdf for show",
      table_name: "countries",
      method_name: "show",
      extra_settings: {
        header: true,
        footer: true,
        page_size: "A4",
        orientation: "Portrait"
      }.to_json,
      content: <<~HTML
        <% @time = Time.zone.now %>
                <table style="width:100%; border-collapse:collapse; margin:4px 0 18px 0; border-bottom:1px solid #E5E7EB;">
  <tr>
    <td style="width:34%; vertical-align:middle; padding:10px 12px 12px 10px;"></td>
    <td style="width:32%; vertical-align:middle; text-align:center; padding:10px 8px;">
      <div style="font-size:17px; color:#111827; font-weight:600; letter-spacing:0.2px;">Countries List</div>
    </td>
    <td style="width:34%; vertical-align:middle; text-align:right; padding:10px 4px 12px 8px;">
      <div style="font-size:10px; color:#6B7280;">Date &nbsp;<span style="color:#111827; font-weight:600;"><%= @time.strftime("%d/%b/%Y") %></span></div>
      <div style="font-size:10px; color:#6B7280; margin-top:4px;">Time &nbsp;<span style="color:#111827; font-weight:600;"><%= @time.strftime("%I:%M %p") %></span></div>
    </td>
  </tr>
</table>


        <div>
          <table class="custom-table">
            <thead class="t_bg">
              <tr>
                <th class="text-center">ID</th>
                <th class="text-center">Code</th>
                <th class="text-center">Title</th>
                <th class="text-center">Comment</th>
              </tr>
            </thead>
            <tbody>
              <% data.each_with_index do |it, index| %>
                <tr>
                  <td class="text-center" width="80"><%= it['id'] %></td>
                  <td class="text-center" width="100"><%= it['code'] %></td>
                  <td class="text-center"><%= it['title'] %></td>
                  <td class="text-center"><%= it['comment'] %></td>
                </tr>
              <% end %>
            </tbody>
          </table>

      HTML

    },
    {
      title: "Product Stocks for index",
      table_name: "product_stocks",
      method_name: "index",
      extra_settings: {
        header: true,
        footer: true,
        page_size: "A4",
        orientation: "Portrait"
      }.to_json,
      content: <<~HTML
        <% @time = Time.zone.now %>
        <table style="width:100%; border-collapse:collapse; margin:4px 0 18px 0; border-bottom:1px solid #E5E7EB;">
  <tr>
    <td style="width:34%; vertical-align:middle; padding:10px 12px 12px 10px;"></td>
    <td style="width:32%; vertical-align:middle; text-align:center; padding:10px 8px;">
      <div style="font-size:17px; color:#111827; font-weight:600; letter-spacing:0.2px;">Product Stocks List</div>
    </td>
    <td style="width:34%; vertical-align:middle; text-align:right; padding:10px 4px 12px 8px;">
      <div style="font-size:10px; color:#6B7280;">Date &nbsp;<span style="color:#111827; font-weight:600;"><%= @time.strftime("%d/%b/%Y") %></span></div>
      <div style="font-size:10px; color:#6B7280; margin-top:4px;">Time &nbsp;<span style="color:#111827; font-weight:600;"><%= @time.strftime("%I:%M %p") %></span></div>
    </td>
  </tr>
</table>

        <div>
          <table class="custom-table">
            <thead class="t_bg">
              <tr>
                <th class="text-center">ID</th>
                <th class="text-center">Code</th>
                <th class="text-center">Title</th>
                <th class="text-center">Comment</th>
              </tr>
            </thead>
            <tbody>
              <% data.each_with_index do |it, index| %>
                <tr>
                  <td class="text-center" width="80"><%= it['id'] %></td>
                  <td class="text-center" width="100"><%= it['code'] %></td>
                  <td class="text-center"><%= it['title'] %></td>
                  <td class="text-center"><%= it['comment'] %></td>
                </tr>
              <% end %>
            </tbody>
          </table>

      HTML

    },
    {
      title: "Product Stocks for show",
      table_name: "product_stocks",
      method_name: "show",
      extra_settings: {
        header: true,
        footer: true,
        page_size: "A4",
        orientation: "Portrait"
      }.to_json,
      content: <<~HTML
        <% @time = Time.zone.now %>
        <table style="width:100%; border-collapse:collapse; margin:4px 0 18px 0; border-bottom:1px solid #E5E7EB;">
  <tr>
    <td style="width:34%; vertical-align:middle; padding:10px 12px 12px 10px;"></td>
    <td style="width:32%; vertical-align:middle; text-align:center; padding:10px 8px;">
      <div style="font-size:17px; color:#111827; font-weight:600; letter-spacing:0.2px;">Product Stocks List</div>
    </td>
    <td style="width:34%; vertical-align:middle; text-align:right; padding:10px 4px 12px 8px;">
      <div style="font-size:10px; color:#6B7280;">Date &nbsp;<span style="color:#111827; font-weight:600;"><%= @time.strftime("%d/%b/%Y") %></span></div>
      <div style="font-size:10px; color:#6B7280; margin-top:4px;">Time &nbsp;<span style="color:#111827; font-weight:600;"><%= @time.strftime("%I:%M %p") %></span></div>
    </td>
  </tr>
</table>

        <div>
          <table class="custom-table">
            <thead class="t_bg">
              <tr>
                <th class="text-center">ID</th>
                <th class="text-center">Code</th>
                <th class="text-center">Title</th>
                <th class="text-center">Comment</th>
              </tr>
            </thead>
            <tbody>
              <% data.each_with_index do |it, index| %>
                <tr>
                  <td class="text-center" width="80"><%= it['id'] %></td>
                  <td class="text-center" width="100"><%= it['code'] %></td>
                  <td class="text-center"><%= it['title'] %></td>
                  <td class="text-center"><%= it['comment'] %></td>
                </tr>
              <% end %>
            </tbody>
          </table>

      HTML

    },
    {
      title: "Staffs PDF for Index",
      table_name: "staffs",
      method_name: "index",
      extra_settings: {
        header: true,
        footer: true,
        page_size: "A4",
        orientation: "Portrait"
      }.to_json,
      content: <<~HTML
        <% @monthly_wage = 0 %>
        <% @advance = 0 %>
        <% @short_pay = 0 %>
        <% @balance = 0 %>
        <% @date = Date.today %>
        <% @time = Time.zone.now %>
        

        <table style="width:100%; border-collapse:collapse; margin:4px 0 18px 0; border-bottom:1px solid #E5E7EB;">
          <tr>
            <td style="width:40%; vertical-align:middle; padding:8px 10px; font-size:10px; color:#111827; white-space:nowrap;"></td>
            <td style="width:20%; vertical-align:middle; text-align:center; padding:8px; font-size:17px; color:#111827; font-weight:600; letter-spacing:0.2px;">Staff Details</td>
            <td style="width:40%; vertical-align:middle; text-align:right; padding:8px 10px; font-size:10px; color:#6B7280; white-space:nowrap;">
              Date: <strong style="color:#111827;"><%= @time.strftime("%d/%b/%Y") %></strong>
              <span style="color:#9CA3AF; margin:0 6px;">|</span>
              Time: <strong style="color:#111827;"><%= @time.strftime("%I:%M %p") %></strong>
            </td>
          </tr>
        </table>

        <div>
          <table class="custom-table">
            <thead class="t_bg">
              <tr>
                <th>Department/Raw</th>
                <th>Code</th>
                <th>Name</th>
                <th>Monthly/Wage</th>
                <th>Advance</th>
                <th>Short-Pay</th>
                <th>Credit</th>
                <th>Debit</th>
                <th>Balance</th>
              </tr>
            </thead>

            <tbody>
              <% data.each do |staff| %>
                <tr>
                  <td class="text-center"><%= staff['department'] %></td>
                  <td class="text-center"><%= staff['code'] %></td>
                  <td class="text-center"><%= staff['name'] %></td>
                  <td class="text-center"><%= number_with_delimiter(staff['monthly_wage']) %></td>
                  <td class="text-center"><%= number_with_delimiter(staff['advance']) %></td>
                  <td class="text-center"><%= number_with_delimiter(staff['short_pay']) %></td>
                  <td class="text-center"><%= number_with_delimiter(staff['credit']) %></td>
                  <td class="text-center"><%= number_with_delimiter(staff['debit']) %></td>
                  <td class="text-center"><b><%= number_with_delimiter(staff['balance']) %></b></td>
                </tr>
              <% end %>
              <tr>
                <th class="text-center t_one">Total</th>
                <td></td>
                <td></td>
                <td class='text-center'><h4><%= number_with_delimiter(data.last.try(:[], 'monthly_wage_total')) %><h4></td>
                <td class='text-center'><h4><%= number_with_delimiter(data.last.try(:[], 'advance_total')) %><h4></td>
                <td class='text-center'><h4><%= data.last.try(:[], 'short_pay_total') %><h4></td>
                <td class='text-center'><h4><%= number_with_delimiter(data.last.try(:[], 'credit_total')) %><h4></td>
                <td class='text-center'><h4><%= number_with_delimiter(data.last.try(:[], 'debit_total')) %><h4></td>
                <td class='text-center'><h4><%= number_with_delimiter(data.last.try(:[], 'balance_total').to_f.round(2)) %><h4></td>
              </tr>
            </tbody>
          </table>

      HTML
    },
    {
      title: "Staffs PDF for Show",
      table_name: "staffs",
      method_name: "show",
      extra_settings: {
        header: true,
        footer: true,
        page_size: "A4",
        orientation: "Portrait"
      }.to_json,
      content: <<~HTML
        <% @monthly_wage = 0 %>
        <% @advance = 0 %>
        <% @short_pay = 0 %>
        <% @balance = 0 %>
        <% @date = Date.today %>
        <% @time = Time.zone.now %>
        

        <table style="width:100%; border-collapse:collapse; margin:4px 0 18px 0; border-bottom:1px solid #E5E7EB;">
          <tr>
            <td style="width:40%; vertical-align:middle; padding:8px 10px; font-size:10px; color:#111827; white-space:nowrap;"></td>
            <td style="width:20%; vertical-align:middle; text-align:center; padding:8px; font-size:17px; color:#111827; font-weight:600; letter-spacing:0.2px;">Staff Details</td>
            <td style="width:40%; vertical-align:middle; text-align:right; padding:8px 10px; font-size:10px; color:#6B7280; white-space:nowrap;">
              Date: <strong style="color:#111827;"><%= @time.strftime("%d/%b/%Y") %></strong>
              <span style="color:#9CA3AF; margin:0 6px;">|</span>
              Time: <strong style="color:#111827;"><%= @time.strftime("%I:%M %p") %></strong>
            </td>
          </tr>
        </table>

        <div>
          <table class="custom-table">
            <thead class="t_bg">
              <tr>
                <th>Department/Raw</th>
                <th>Code</th>
                <th>Name</th>
                <th>Monthly/Wage</th>
                <th>Advance</th>
                <th>Short-Pay</th>
                <th>Credit</th>
                <th>Debit</th>
                <th>Balance</th>
              </tr>
            </thead>

            <tbody>
              <% data.each do |staff| %>
                <tr>
                  <td class="text-center"><%= staff['department'] %></td>
                  <td class="text-center"><%= staff['code'] %></td>
                  <td class="text-center"><%= staff['name'] %></td>
                  <td class="text-center"><%= number_with_delimiter(staff['monthly_wage']) %></td>
                  <td class="text-center"><%= number_with_delimiter(staff['advance']) %></td>
                  <td class="text-center"><%= number_with_delimiter(staff['short_pay']) %></td>
                  <td class="text-center"><%= number_with_delimiter(staff['credit']) %></td>
                  <td class="text-center"><%= number_with_delimiter(staff['debit']) %></td>
                  <td class="text-center"><b><%= number_with_delimiter(staff['balance']) %></b></td>
                </tr>
              <% end %>
              <tr>
                <th class="text-center t_one">Total</th>
                <td></td>
                <td></td>
                <td class='text-center'><h4><%= number_with_delimiter(data.last.try(:[], 'monthly_wage_total')) %><h4></td>
                <td class='text-center'><h4><%= number_with_delimiter(data.last.try(:[], 'advance_total')) %><h4></td>
                <td class='text-center'><h4><%= data.last.try(:[], 'short_pay_total') %><h4></td>
                <td class='text-center'><h4><%= number_with_delimiter(data.last.try(:[], 'credit_total')) %><h4></td>
                <td class='text-center'><h4><%= number_with_delimiter(data.last.try(:[], 'debit_total')) %><h4></td>
                <td class='text-center'><h4><%= number_with_delimiter(data.last.try(:[], 'balance_total').to_f.round(2)) %><h4></td>
              </tr>
            </tbody>
          </table>

      HTML
    },
    {
      title: "Staffs PDF for Payable",
      table_name: "staffs",
      method_name: "payable",
      extra_settings: {
        header: true,
        footer: true,
        page_size: "A4",
        orientation: "Portrait"
      }.to_json,
      content: <<~HTML
        <% @monthly_wage = 0 %>
        <% @advance = 0 %>
        <% @short_pay = 0 %>
        <% @balance = 0 %>
        <% @date = Date.today %>
        <% @time = Time.zone.now %>

        <table style="width:100%; border-collapse:collapse; margin:4px 0 18px 0; border-bottom:1px solid #E5E7EB;">
          <tr>
            <td style="width:40%; vertical-align:middle; padding:8px 10px; font-size:10px; color:#111827; white-space:nowrap;"></td>
            <td style="width:20%; vertical-align:middle; text-align:center; padding:8px; font-size:17px; color:#111827; font-weight:600; letter-spacing:0.2px;">Payable Staff Details</td>
            <td style="width:40%; vertical-align:middle; text-align:right; padding:8px 10px; font-size:10px; color:#6B7280; white-space:nowrap;">
              Date: <strong style="color:#111827;"><%= @time.strftime("%d/%b/%Y") %></strong>
              <span style="color:#9CA3AF; margin:0 6px;">|</span>
              Time: <strong style="color:#111827;"><%= @time.strftime("%I:%M %p") %></strong>
            </td>
          </tr>
        </table>

        <div>
          <table class="custom-table">
            <thead class="t_bg">
              <tr>
                <th>Status</th>
                <th>Code</th>
                <th>Name</th>
                <th>Father</th>
                <th>Date of Joining</th>
                <th>Monthly/Wage</th>
                <th>Department/Raw</th>
                <th>Balance</th>
              </tr>
            </thead>

            <tbody>
              <% data.each do |staff| %>
                <% if staff['balance'].to_f > 0 %>
                  <tr>
                    <td><%= staff['staff_type'] %></td>
                    <td><%= staff['code'] %></td>
                    <td><%= staff['name'] %></td>
                    <td><%= staff['father'] %></td>
                    <td><%= staff['date_of_joining'].present? ? Time.zone.parse(staff['date_of_joining'].to_s).strftime("%A, %d-%b-%y") : "" %></td>

                    <td>
                      <%= number_with_delimiter(staff['staff_salary_or_wage'].to_f.round(2)) %>
                      <% @monthly_wage += staff['staff_salary_or_wage'].to_f.round(2) %>
                    </td>

                    <td>
                      <%= staff['department_title'] || "" %>
                    </td>

                    <td>
                      <%= number_with_delimiter(staff['balance'].to_f.round(2)) %>
                      <% @balance += staff['balance'].to_f.round(2) %>
                    </td>
                  </tr>
                <% end %>
              <% end %>

              <tr class="lite-gray">
                <th>Total</th>
                <td colspan="4"></td>
                <td><h4><%= number_with_delimiter(@monthly_wage.to_f.round(2)) %></h4></td>
                <td><h4><%= @short_pay.to_f.round(2) %></h4></td>
                <td><h4><%= number_with_delimiter(@balance.to_f.round(2)) %></h4></td>
              </tr>
            </tbody>
          </table>

      HTML
    },
    {
      title: "Staffs PDF for receiveable",
      table_name: "staffs",
      method_name: "receiveable",
      extra_settings: {
        header: true,
        footer: true,
        page_size: "A4",
        orientation: "Portrait"
      }.to_json,
      content: <<~HTML
        <% @monthly_wage = 0 %>
        <% @advance = 0 %>
        <% @short_pay = 0 %>
        <% @balance = 0 %>
        <% @date = Date.today %>
        <% @time = Time.zone.now %>

        <table style="width:100%; border-collapse:collapse; margin:4px 0 18px 0; border-bottom:1px solid #E5E7EB;">
          <tr>
            <td style="width:40%; vertical-align:middle; padding:8px 10px; font-size:10px; color:#111827; white-space:nowrap;"></td>
            <td style="width:20%; vertical-align:middle; text-align:center; padding:8px; font-size:17px; color:#111827; font-weight:600; letter-spacing:0.2px;">Receivables Staff Details</td>
            <td style="width:40%; vertical-align:middle; text-align:right; padding:8px 10px; font-size:10px; color:#6B7280; white-space:nowrap;">
              Date: <strong style="color:#111827;"><%= @time.strftime("%d/%b/%Y") %></strong>
              <span style="color:#9CA3AF; margin:0 6px;">|</span>
              Time: <strong style="color:#111827;"><%= @time.strftime("%I:%M %p") %></strong>
            </td>
          </tr>
        </table>

        <div>
          <table class="custom-table">
            <thead class="t_bg">
              <tr>
                <th>Status</th>
                <th>Code</th>
                <th>Name</th>
                <th>Father</th>
                <th>Date of Joining</th>
                <th>Monthly/Wage</th>
                <th>Department/Raw</th>
                <th>Balance</th>
              </tr>
            </thead>

            <tbody>
              <% data.each do |staff| %>
                <% if staff['balance'].to_f < 0 %>
                  <tr>
                    <td><%= staff['staff_type'] %></td>
                    <td><%= staff['code'] %></td>
                    <td><%= staff['name'] %></td>
                    <td><%= staff['father'] %></td>
                    <td><%= staff['date_of_joining'].present? ? Time.zone.parse(staff['date_of_joining'].to_s).strftime("%A, %d-%b-%y") : "" %></td>

                    <td>
                      <%= number_with_delimiter(staff['staff_salary_or_wage'].to_f.round(2)) %>
                      <% @monthly_wage += staff['staff_salary_or_wage'].to_f.round(2) %>
                    </td>

                    <td>
                      <%= staff['department_title'] || "" %>
                    </td>

                    <td>
                      <%= number_with_delimiter(staff['balance'].to_f.round(2)) %>
                      <% @balance += staff['balance'].to_f.round(2) %>
                    </td>
                  </tr>
                <% end %>
              <% end %>

              <tr class="lite-gray">
                <th>Total</th>
                <td colspan="4"></td>
                <td><h4><%= number_with_delimiter(@monthly_wage.to_f.round(2)) %></h4></td>
                <td><h4><%= @short_pay.to_f.round(2) %></h4></td>
                <td><h4><%= number_with_delimiter(@balance.to_f.round(2)) %></h4></td>
              </tr>
            </tbody>
          </table>

      HTML
    },
{
  title: "Payments Pdf for index",
  table_name: "payments",
  method_name: "index",
  extra_settings: {
    header: true,
    footer: true,
    page_size: "A4",
    orientation: "Portrait"
  }.to_json,
  content: <<~HTML
    <% @time = Time.zone.now %>
    <% show_code = data.any? { |it| it['code'].present? } %>
    <table style="width:100%; border-collapse:collapse; margin:4px 0 18px 0; border-bottom:1px solid #E5E7EB;">
      <tr>
        <td style="width:34%; vertical-align:middle; padding:10px 12px 12px 10px;"></td>
        <td style="width:32%; vertical-align:middle; text-align:center; padding:10px 8px;">
          <div style="font-size:17px; color:#111827; font-weight:600; letter-spacing:0.2px;">Account Transactions</div>
        </td>
        <td style="width:34%; vertical-align:middle; text-align:right; padding:10px 4px 12px 8px;">
          <div style="font-size:10px; color:#6B7280;">Date &nbsp;<span style="color:#111827; font-weight:600;"><%= @time.strftime("%d/%b/%Y") %></span></div>
          <div style="font-size:10px; color:#6B7280; margin-top:4px;">Time &nbsp;<span style="color:#111827; font-weight:600;"><%= @time.strftime("%I:%M %p") %></span></div>
        </td>
      </tr>
    </table>

    <div>
      <table class="custom-table">
        <thead class="t_bg">
          <tr>
            <th class="text-center">ID</th>
            <% if show_code %><th class="text-center">Code</th><% end %>
            <th class="text-center">Account</th>
            <th class="text-center">Debit</th>
            <th class="text-center">Credit</th>
            <th class="text-center">Balance</th>
            <th class="text-center">Summary</th>
            <th class="text-center">Posted</th>
          </tr>
        </thead>
        <tbody>
          <% total_debit = 0.0 %>
          <% total_credit = 0.0 %>
          <% data.each do |it| %>
            <% total_debit += it['debit'].to_f %>
            <% total_credit += it['credit'].to_f %>
            <tr>
              <td class="text-center"><%= it['id'] %></td>
              <% if show_code %><td class="text-center" style="white-space:nowrap;"><%= it['code'].presence || '—' %></td><% end %>
              <td class="text-center"><%= it['account_title'] %></td>
              <td class="text-center"><%= number_with_delimiter(it['debit'].to_f.round(2)) if it['debit'].to_f.nonzero? %></td>
              <td class="text-center"><%= number_with_delimiter(it['credit'].to_f.round(2)) if it['credit'].to_f.nonzero? %></td>
              <td class="text-center"><%= number_with_delimiter(it['amount'].to_f.round(2)) %></td>
              <td class="text-left" style="font-size:9px; line-height:1.5;">
                <%= it['note'] %>
                <% if it['counterparty'].present? %>
                  <div style="font-weight:700; margin-top:4px;"><%= it['counterparty'] %></div>
                <% end %>
              </td>
              <td class="text-center" width="100"><%= Time.zone.parse(it['created_at'].to_s).strftime('%d-%b-%y') if it['created_at'].present? %></td>
            </tr>
          <% end %>
          <tr class="lite-gray">
            <th colspan="<%= show_code ? 3 : 2 %>">Total</th>
            <th class="text-center"><%= number_with_delimiter(total_debit.round(2)) %></th>
            <th class="text-center"><%= number_with_delimiter(total_credit.round(2)) %></th>
            <th class="text-center"><%= number_with_delimiter((total_credit - total_debit).round(2)) %></th>
            <td colspan="2"></td>
          </tr>
        </tbody>
      </table>
    </div>

  HTML

},

    {
      title: "Payments Pdf for index (Opening Balance)",
      table_name: "payments",
      method_name: "index",
      extra_settings: {
        header: false,
        footer: false,
        page_size: "A4",
        orientation: "Portrait"
      }.to_json,
      content: <<~HTML
        <%# Laid out as the old payments "1-ASC OP" PDF (payments/_payment_ob):
            oldest first, so Balance reads down like a ledger, with the opening
            and current balance above. amount is the account's running balance
            after each payment, so they only mean something for one account;
            a list of several gets no figures and the plain title. %>
        <%
          rows = data.sort_by { |it| [Time.zone.parse(it['created_at'].to_s).to_i, it['id'].to_i] }
          single_account = rows.map { |it| it['account_id'] }.uniq.size == 1
          fmt = ->(value) { v = value.to_f.round(2); number_with_delimiter(v == v.to_i ? v.to_i : v) }
          if single_account
            opening_balance = rows.first['amount'].to_f - (rows.first['credit'].to_f - rows.first['debit'].to_f)
            current_balance = rows.last['amount'].to_f
          end
          dates = rows.filter_map { |it| Time.zone.parse(it['created_at'].to_s)&.to_date if it['created_at'].present? }
          from = (extras['from'].presence && Time.zone.parse(extras['from'].to_s)&.to_date) || dates.min
          to = (extras['to'].presence && Time.zone.parse(extras['to'].to_s)&.to_date) || dates.max
          total_debit = rows.sum { |it| it['debit'].to_f }
          total_credit = rows.sum { |it| it['credit'].to_f }
          # The company line the old PDF's header printed (admin_name_on_nav).
          company = @pos_setting&.brand_name
          # The voucher code (POS settings -> Voucher Codes), when these
          # payments have one.
          show_code = rows.any? { |it| it['code'].present? }
        %>
        <style>
          .ob-table { width: 100%; border-collapse: collapse; font-size: 12px; }
          .ob-table th, .ob-table td { border: 1px solid #111827; padding: 6px 7px; vertical-align: middle; }
          .ob-table th { background: #F3F4F6; font-weight: 700; }
          .ob-num { text-align: right; white-space: nowrap; }
          .ob-remark p { margin: 2px 0; }
          .ob-strong { font-weight: 700; }
        </style>

        <% if company.present? %>
          <h2 style="text-align: center; margin: 0 0 14px 0; font-size: 20px;"><%= company %></h2>
        <% end %>
        <table style="width: 100%; margin-bottom: 14px;">
          <tr>
            <td style="vertical-align: top;">
              <h1 style="font-size: 20px; margin: 0;"><%= single_account ? 'Payments by Opening Balance' : 'Payments List' %></h1>
            </td>
            <td style="vertical-align: top; text-align: right; font-size: 13px; font-weight: 700; line-height: 1.8;">
              <% if single_account %>
                <div>Opening Balance: <%= fmt.(opening_balance) %></div>
                <div>Current Balance: <%= fmt.(current_balance) %></div>
              <% end %>
            </td>
          </tr>
        </table>

        <div style="border: 1px solid #111827; padding: 10px 12px; margin-bottom: 16px; font-size: 14px; font-weight: 700;">
          Dated: <%= from&.strftime('%d/%m/%Y') %> TO <%= to&.strftime('%d/%m/%Y') %>
        </div>

        <table class="ob-table">
          <thead>
            <tr>
              <th style="text-align: left;" width="80">Date</th>
              <% if show_code %><th style="text-align: left;" width="80">Code</th><% end %>
              <th style="text-align: left;" width="95">Account</th>
              <th style="text-align: left;">Remarks</th>
              <th class="ob-num" width="75">Debit</th>
              <th class="ob-num" width="75">Credit</th>
              <th class="ob-num" width="80">Balance</th>
            </tr>
          </thead>
          <tbody>
            <% rows.each do |it| %>
              <% bill = it['bill_summary'] %>
              <tr>
                <td><%= Time.zone.parse(it['created_at'].to_s).strftime('%d/%m/%Y') if it['created_at'].present? %></td>
                <% if show_code %><td style="white-space: nowrap;"><%= it['code'].presence || '—' %></td><% end %>
                <td><%= it['account_title'] %></td>
                <td class="ob-remark">
                  <% if it['note'].present? %><p><%= it['note'] %></p><% end %>
                  <% if bill.present? %>
                    <% Array(bill['items']).each do |line| %>
                      <p class="ob-strong"><%= line %></p>
                    <% end %>
                    <p class="ob-strong">Total: <%= bill['total'].to_f %></p>
                  <% end %>
                  <% if it['counterparty'].present? %><p class="ob-strong"><%= it['counterparty'] %></p><% end %>
                </td>
                <td class="ob-num"><%= fmt.(it['debit']) %></td>
                <td class="ob-num"><%= fmt.(it['credit']) %></td>
                <td class="ob-num"><%= fmt.(it['amount']) %></td>
              </tr>
            <% end %>
            <%# The blank cells keep a top rule: without it wkhtmltopdf drops
                the last row's bottom border under them. %>
            <tr>
              <td style="border: 0; border-top: 1px solid #111827;"></td>
              <% if show_code %><td style="border: 0; border-top: 1px solid #111827;"></td><% end %>
              <td style="border: 0; border-top: 1px solid #111827;"></td>
              <th class="ob-num">Total:</th>
              <th class="ob-num"><%= fmt.(total_debit) %></th>
              <th class="ob-num"><%= fmt.(total_credit) %></th>
              <td style="border: 0; border-top: 1px solid #111827;"></td>
            </tr>
          </tbody>
        </table>

      HTML

    },
    {
      title: "Payments Pdf for show",
      table_name: "payments",
      method_name: "show",
      extra_settings: {
        header: true,
        footer: true,
        page_size: "A4",
        orientation: "Portrait"
      }.to_json,
      content: <<~HTML
        <% @time = Time.zone.now %>
                <table style="width:100%; border-collapse:collapse; margin:4px 0 18px 0; border-bottom:1px solid #E5E7EB;">
  <tr>
    <td style="width:34%; vertical-align:middle; padding:10px 12px 12px 10px;"></td>
    <td style="width:32%; vertical-align:middle; text-align:center; padding:10px 8px;">
      <div style="font-size:17px; color:#111827; font-weight:600; letter-spacing:0.2px;">Payment</div>
    </td>
    <td style="width:34%; vertical-align:middle; text-align:right; padding:10px 4px 12px 8px;">
      <div style="font-size:10px; color:#6B7280;">Date &nbsp;<span style="color:#111827; font-weight:600;"><%= @time.strftime("%d/%b/%Y") %></span></div>
      <div style="font-size:10px; color:#6B7280; margin-top:4px;">Time &nbsp;<span style="color:#111827; font-weight:600;"><%= @time.strftime("%I:%M %p") %></span></div>
    </td>
  </tr>
</table>


        <div>
          <table class="custom-table">
            <thead class="t_bg">
              <tr>
                <th class="text-center">ID</th>
                <th class="text-center">Code</th>
                <th class="text-center">Transaction Date</th>
                <th class="text-center">Posted Date</th>
                <th class="text-center">Credit</th>
                <th class="text-center">Debit</th>
                <th class="text-center">Balance</th>
              </tr>
            </thead>
            <tbody>
              <% data.each_with_index do |it, index| %>
                <tr>
                  <td class="text-center" width="80"><%= it['id'] %></td>
                  <td class="text-center" width="100"><%= it['code'] %></td>
                  <%# The dates arrive as JSON strings ("2026-10-19T10:44:09.000+05:00"); shown as the list shows them. %>
                  <td class="text-center"><%= it['transaction_at'].present? ? Time.zone.parse(it['transaction_at'].to_s).strftime('%d/%b/%Y') : '' %></td>
                  <td class="text-center"><%= it['created_at'].present? ? Time.zone.parse(it['created_at'].to_s).strftime('%d/%b/%Y %I:%M %p') : '' %></td>
                  <td class="text-center"><%= number_with_delimiter(it['credit'].to_f.round(2)) if it['credit'].present? %></td>
                  <td class="text-center"><%= number_with_delimiter(it['debit'].to_f.round(2)) if it['debit'].present? %></td>
                  <%# payments has no balance column: amount is the account's running balance at this payment. %>
                  <td class="text-center"><%= number_with_delimiter(it['amount'].to_f.round(2)) %></td>
                </tr>
              <% end %>
            </tbody>
          </table>

      HTML

    },
    {
      title: "Expense Vouchers PDF for index",
      table_name: "expense_vouchers",
      method_name: "index",
      extra_settings: {
        header: true,
        footer: true,
        page_size: "A4",
        orientation: "Portrait"
      }.to_json,
      content: <<~HTML
        <% @time = Time.zone.now %>
                <table style="width:100%; border-collapse:collapse; margin:4px 0 18px 0; border-bottom:1px solid #E5E7EB;">
  <tr>
    <td style="width:34%; vertical-align:middle; padding:10px 12px 12px 10px;"></td>
    <td style="width:32%; vertical-align:middle; text-align:center; padding:10px 8px;">
      <div style="font-size:17px; color:#111827; font-weight:600; letter-spacing:0.2px;">Expense Vouchers List</div>
    </td>
    <td style="width:34%; vertical-align:middle; text-align:right; padding:10px 4px 12px 8px;">
      <div style="font-size:10px; color:#6B7280;">Date &nbsp;<span style="color:#111827; font-weight:600;"><%= @time.strftime("%d/%b/%Y") %></span></div>
      <div style="font-size:10px; color:#6B7280; margin-top:4px;">Time &nbsp;<span style="color:#111827; font-weight:600;"><%= @time.strftime("%I:%M %p") %></span></div>
    </td>
  </tr>
</table>


        <div>
          <table class="custom-table">
            <thead class="t_bg">
              <tr>
                <th class="text-center">ID</th>
                <th class="text-center">Code</th>
                <th class="text-center">Voucher Date</th>
                <th class="text-center">Expense Type</th>
                <th class="text-center">Credit</th>
                <th class="text-center">Debit</th>
                <th class="text-center">Comment</th>
              </tr>
            </thead>
            <tbody>
              <% data.each_with_index do |it, index| %>
                <% 
                  expense_voucher = ExpenseVoucher.find_by(id: it['id'])
                  total_credit = expense_voucher&.expense_entry_vouchers&.sum(:credit).to_f.round(2) || 0.0
                  total_debit = expense_voucher&.expense_entry_vouchers&.sum(:debit).to_f.round(2) || 0.0
                %>
                <tr>
                  <td class="text-center" width="80"><%= it['id'] %></td>
                  <td class="text-center" width="100"><%= it['code'] %></td>
                  <td class="text-center"><%= it['created_at'].present? ? Time.zone.parse(it['created_at'].to_s).strftime("%d/%b/%Y %I:%M %p") : '' %></td>
                  <td class="text-center"><%= ExpenseType.find_by(id: it['expense_type_id'])&.title || it['expense_type_id'] %></td>
                  <td class="text-center"><%= number_with_delimiter(total_credit) %></td>
                  <td class="text-center"><%= number_with_delimiter(total_debit) %></td>
                  <td class="text-center"><%= it['comment'] %></td>
                </tr>
              <% end %>
            </tbody>
          </table>

      HTML
    },
    {
      title: "Expense Vouchers PDF for show",
      table_name: "expense_vouchers",
      method_name: "show",
      extra_settings: {
        header: true,
        footer: true,
        page_size: "A4",
        orientation: "Portrait"
      }.to_json,
      content: <<~HTML
        <style>
          .box-container {
            display: table;
            width: 100%;
            margin: 0 -20px 25px;
            border-spacing: 15px;
          }
          .info-box {
            display: table-cell;
            width: 48%;
            vertical-align: top;
            background: white;
            border: 1px solid #6B7280;
            border-radius: 8px;
            padding: 20px;
            box-shadow: 0 2px 6px rgba(0,0,0,0.15);
            transition: transform 0.2s, box-shadow 0.2s;
          }
          .info-box:hover {
            transform: translateY(-2px);
            box-shadow: 0 4px 12px rgba(0,0,0,0.2);
          }
          .info-box h3 {
            margin: 0 0 18px 0;
            font-size: 18px;
            font-weight: 600;
            color: #1F2937;
            padding-bottom: 12px;
            border-bottom: 1px solid #6B7280;
          }
          .info-box .detail-row {
            display: table;
            width: 100%;
          }
          .info-box .detail-label {
            display: table-cell;
            width: 45%;
            font-weight: 600;
            color: #4B5563;
            font-size: 12px;
            padding-right: 10px;
          }
          .info-box .detail-value {
            display: table-cell;
            font-size: 14px;
            color: #111827;
            font-weight: 500;
          }
          
          .justification-box {
            background: white;
            border: 1px solid #6B7280;
            border-radius: 8px;
            padding: 20px;
            margin-bottom: 25px;
            box-shadow: 0 2px 6px rgba(0,0,0,0.15);
          }
          .justification-box h3 {
            margin: 0 0 15px 0;
            font-size: 18px;
            font-weight: 600;
            color: #1F2937;
          }
          .justification-content {
            min-height: 100px;
            padding: 15px;
            background: #F3F4F6;
            border-radius: 4px;
            border: 1px solid #9CA3AF;
            font-size: 14px;
            line-height: 1.6;
            color: #374151;
          }
          .signature-section {
            display: table;
            width: 100%;
            border-spacing: 15px;
            margin-top: 30px;
          }
          .signature-box {
            display: table-cell;
            width: 48%;
            background: white;
            border: 1px solid #6B7280;
            border-radius: 8px;
            padding: 20px;
            min-height: 120px;
            box-shadow: 0 2px 6px rgba(0,0,0,0.15);
          }
          .signature-box strong {
            display: block;
            font-size: 14px;
            color: #374151;
            margin-bottom: 15px;
            font-weight: 600;
          }
          .signature-line {
            margin-top: 60px;
            padding-top: 10px;
            border-top: 1px solid #6B7280;
            font-size: 13px;
            color: #4B5563;
            min-height: 30px;
          }
        </style>
        <% @time = Time.zone.now %>
        <% 
          # Handle data as array, ActiveRecord object, or hash
          if data.is_a?(Array) && data.first.is_a?(Hash)
            voucher_data = data.first
            expense_voucher = ExpenseVoucher.find_by(id: voucher_data['id'])
          elsif data.is_a?(ExpenseVoucher)
            expense_voucher = data
            voucher_data = data.as_json
          elsif data.is_a?(Hash)
            voucher_data = data
            expense_voucher = ExpenseVoucher.find_by(id: voucher_data['id'])
          else
            voucher_data = data.as_json
            expense_voucher = ExpenseVoucher.find_by(id: voucher_data['id'])
          end
          total_credit = expense_voucher&.expense_entry_vouchers&.sum(:credit).to_f.round(2) || 0.0
          total_debit = expense_voucher&.expense_entry_vouchers&.sum(:debit).to_f.round(2) || 0.0
        %>
        
                <table style="width:100%; border-collapse:collapse; margin:4px 0 18px 0; border-bottom:1px solid #E5E7EB;">
  <tr>
    <td style="width:34%; vertical-align:middle; padding:10px 12px 12px 10px;"></td>
    <td style="width:32%; vertical-align:middle; text-align:center; padding:10px 8px;">
      <div style="font-size:17px; color:#111827; font-weight:600; letter-spacing:0.2px;">Expense Voucher</div>
    </td>
    <td style="width:34%; vertical-align:middle; text-align:right; padding:10px 4px 12px 8px;">
      <div style="font-size:10px; color:#6B7280;">Date &nbsp;<span style="color:#111827; font-weight:600;"><%= @time.strftime("%d/%b/%Y") %></span></div>
      <div style="font-size:10px; color:#6B7280; margin-top:4px;">Time &nbsp;<span style="color:#111827; font-weight:600;"><%= @time.strftime("%I:%M %p") %></span></div>
    </td>
  </tr>
</table>


        <!-- Boxes and Details Section -->
        <div class="box-container">
          <!-- Left Column: Voucher Details Box -->
          <div class="info-box">
            <h3>Voucher Details</h3>
            <div class="detail-row">
              <div class="detail-label">Voucher Code:</div>
              <div class="detail-value"><strong><%= voucher_data['code'].presence || 'N/A' %></strong></div>
            </div>
            <div class="detail-row">
              <div class="detail-label">Total Credit:</div>
              <div class="detail-value" style="color: #15803d; font-weight: 700; font-size: 16px;"><%= number_with_delimiter(total_credit) %></div>
            </div>
            <div class="detail-row">
              <div class="detail-label">Total Debit:</div>
              <div class="detail-value" style="color: #b91c1c; font-weight: 700; font-size: 16px;"><%= number_with_delimiter(total_debit) %></div>
            </div>
          </div>
          
          <!-- Right Column: Payment Information Box -->
          <div class="info-box">
            <h3>Payment Information</h3>
            <div class="detail-row">
              <div class="detail-label">Report Date & Time:</div>
              <div class="detail-value"><%= voucher_data['created_at'].present? ? Time.zone.parse(voucher_data['created_at'].to_s).strftime('%B %d, %Y') : 'N/A' %></div>
            </div>
            <div class="detail-row">
              <div class="detail-label">Total Entries:</div>
              <div class="detail-value" style="font-weight: 700; color: #4B5563;"><%= expense_voucher&.expense_entry_vouchers&.count || 0 %> entries</div>
            </div>
          </div>
        </div>

        <div style="margin-bottom: 30px;">
          <table class="custom-table" style="width: 100%; border-collapse: collapse; background: white; box-shadow: 0 2px 8px rgba(0,0,0,0.1); border-radius: 6px; overflow: hidden;">
            <thead class="t_bg">
              <tr>
                <th class="text-center" style="padding: 15px 12px; font-weight: 600; font-size: 13px; text-transform: uppercase; letter-spacing: 0.5px;">#</th>
                <th class="text-center" style="padding: 15px 12px; font-weight: 600; font-size: 13px; text-transform: uppercase; letter-spacing: 0.5px;">Expense Type</th>
                <th class="text-center" style="padding: 15px 12px; font-weight: 600; font-size: 13px; text-transform: uppercase; letter-spacing: 0.5px;">Comment</th>
                <th class="text-center" style="padding: 15px 12px; font-weight: 600; font-size: 13px; text-transform: uppercase; letter-spacing: 0.5px;">Credit</th>
                <th class="text-center" style="padding: 15px 12px; font-weight: 600; font-size: 13px; text-transform: uppercase; letter-spacing: 0.5px;">Debit</th>
              </tr>
            </thead>
            <tbody>
              <% entry_count = 0 %>
              <% expense_voucher&.expense_entry_vouchers&.each do |entry| %>
                <% entry_count += 1 %>
                <tr style="border-bottom: 1px solid #e9ecef;">
                  <td class="text-center" style="padding: 12px; font-size: 13px; color: #374151; font-weight: 600;"><%= entry_count %></td>
                  <td class="text-center" style="padding: 12px; font-size: 13px; color: #111827; font-weight: 600;"><%= entry.expense_type&.title || 'N/A' %></td>
                  <td class="text-center" style="padding: 12px; font-size: 13px; color: #4B5563;"><%= entry.comment.presence || '<span style="color: #6B7280; font-style: italic;">No comment</span>'.html_safe %></td>
                  <td class="text-center" style="padding: 12px; font-size: 13px; color: #15803d; font-weight: 600;"><%= entry.credit.to_f > 0 ? number_with_delimiter(entry.credit.to_f.round(2)) : '-' %></td>
                  <td class="text-center" style="padding: 12px; font-size: 13px; color: #b91c1c; font-weight: 600;"><%= entry.debit.to_f > 0 ? number_with_delimiter(entry.debit.to_f.round(2)) : '-' %></td>
                </tr>
              <% end %>
              <tr style="font-weight: 700; background-color: #E5E7EB;">
                <td colspan="3" class="text-center" style="padding: 15px 12px; text-align: right; padding-right: 20px; font-size: 14px; color: #111827;">TOTAL</td>
                <td class="text-center" style="padding: 15px 12px; font-size: 16px; color: #15803d;"><%= number_with_delimiter(total_credit) %></td>
                <td class="text-center" style="padding: 15px 12px; font-size: 16px; color: #b91c1c;"><%= number_with_delimiter(total_debit) %></td>
              </tr>
            </tbody>
          </table>


        <!-- Justification/Comments Section -->
        <div class="justification-box">
          <h3>Justification / Comments</h3>
          <div class="justification-content">
            <%= voucher_data['comment'].presence || '<span style="color: #6B7280; font-style: italic;">No comments or justification provided for this expense voucher.</span>'.html_safe %>
          </div>
        </div>

        <!-- Approval/Signature Section -->
        <div class="signature-section">
          <div class="signature-box">
            <strong>Submitted By</strong>
            <div class="signature-line">
              <%= current_user&.name || '___________________' %>
            </div>
          </div>
          <div class="signature-box">
            <strong>Approved By (VP/President)</strong>
            <div class="signature-line">
              ___________________
            </div>
          </div>
        </div>
      HTML
    },
    {
      title: "Expenses PDF for index",
      table_name: "expenses",
      method_name: "index",
      extra_settings: {
        header: true,
        footer: true,
        page_size: "A4",
        orientation: "Portrait"
      }.to_json,
      content: <<~HTML
        <% @time = Time.zone.now %>
                <table style="width:100%; border-collapse:collapse; margin:4px 0 18px 0; border-bottom:1px solid #E5E7EB;">
  <tr>
    <td style="width:34%; vertical-align:middle; padding:10px 12px 12px 10px;"></td>
    <td style="width:32%; vertical-align:middle; text-align:center; padding:10px 8px;">
      <div style="font-size:17px; color:#111827; font-weight:600; letter-spacing:0.2px;">Expenses List</div>
    </td>
    <td style="width:34%; vertical-align:middle; text-align:right; padding:10px 4px 12px 8px;">
      <div style="font-size:10px; color:#6B7280;">Date &nbsp;<span style="color:#111827; font-weight:600;"><%= @time.strftime("%d/%b/%Y") %></span></div>
      <div style="font-size:10px; color:#6B7280; margin-top:4px;">Time &nbsp;<span style="color:#111827; font-weight:600;"><%= @time.strftime("%I:%M %p") %></span></div>
    </td>
  </tr>
</table>


        <div>
          <table class="custom-table">
            <thead class="t_bg">
              <tr>
                <th class="text-center">ID</th>
                <th class="text-center">Date</th>
                <th class="text-center">Type Wise</th>
                <th class="text-center">Credit</th>
                <th class="text-center">Debit</th>
                <th class="text-center">Paid By</th>
                <th class="text-center">Expense Remark</th>
                <th class="text-center">Comment</th>
              </tr>
            </thead>
            <tbody>
              <% data.each_with_index do |exp, index| %>
                <tr>
                  <td class="text-center" width="80"><%= exp['id'] || exp[:id] %></td>
                  <td class="text-center"><%= exp['date'] || exp[:date] %></td>
                  <td class="text-center"><%= (exp['type_wise'] || exp[:type_wise]).is_a?(Array) ? (exp['type_wise'] || exp[:type_wise]).join(', ') : (exp['type_wise'] || exp[:type_wise]) %></td>
                  <td class="text-center"><%= number_with_delimiter((exp['credit'] || exp[:credit] || 0).to_f.round(2)) %></td>
                  <td class="text-center"><%= number_with_delimiter((exp['debit'] || exp[:debit] || 0).to_f.round(2)) %></td>
                  <td class="text-center"><%= (exp['paid_by'] || exp[:paid_by]).is_a?(Array) ? (exp['paid_by'] || exp[:paid_by]).join(', ') : (exp['paid_by'] || exp[:paid_by]) %></td>
                  <td class="text-center"><%= exp['expense_remark'] || exp[:expense_remark] %></td>
                  <td class="text-center"><%= (exp['comment'] || exp[:comment]).is_a?(Array) ? (exp['comment'] || exp[:comment]).join(', ') : (exp['comment'] || exp[:comment]) %></td>
                </tr>
              <% end %>
              <% 
                total_credit = (data || []).reduce(0) do |sum, d|
                  credit_val = d.is_a?(Hash) ? (d['credit'] || d[:credit]) : (d.respond_to?(:credit) ? d.credit : 0)
                  sum + (credit_val.to_f rescue 0)
                end
                total_debit = (data || []).reduce(0) do |sum, d|
                  debit_val = d.is_a?(Hash) ? (d['debit'] || d[:debit]) : (d.respond_to?(:debit) ? d.debit : 0)
                  sum + (debit_val.to_f rescue 0)
                end
              %>
              <tr>
                <th colspan="2" class="t_one"><h2>Total</h2></th>
                <th></th>
                <th class="text-center"><h2><%= number_with_delimiter(total_credit.round(2)) %></h2></th>
                <th class="text-center"><h2><%= number_with_delimiter(total_debit.round(2)) %></h2></th>
                <th></th>
                <th></th>
                <th></th>
              </tr>
            </tbody>
          </table>

      HTML
    },
    {
      title: "Expenses PDF for show",
      table_name: "expenses",
      method_name: "show",
      extra_settings: {
        header: true,
        footer: true,
        page_size: "A4",
        orientation: "Portrait"
      }.to_json,
      content: <<~HTML
        <style>
          .box-container {
            display: table;
            width: 100%;
            margin: 0 -20px 25px;
            border-spacing: 15px;
          }
          .info-box {
            display: table-cell;
            width: 48%;
            vertical-align: top;
            background: white;
            border: 1px solid #6B7280;
            border-radius: 8px;
            padding: 20px;
            box-shadow: 0 2px 6px rgba(0,0,0,0.15);
            transition: transform 0.2s, box-shadow 0.2s;
          }
          .info-box:hover {
            transform: translateY(-2px);
            box-shadow: 0 4px 12px rgba(0,0,0,0.2);
          }
          .info-box h3 {
            margin: 0 0 18px 0;
            font-size: 18px;
            font-weight: 600;
            color: #1F2937;
            padding-bottom: 12px;
            border-bottom: 1px solid #6B7280;
          }
          .info-box .detail-row {
            display: table;
            width: 100%;
          }
          .info-box .detail-label {
            display: table-cell;
            width: 45%;
            font-weight: 600;
            color: #4B5563;
            font-size: 12px;
            padding-right: 10px;
          }
          .info-box .detail-value {
            display: table-cell;
            font-size: 14px;
            color: #111827;
            font-weight: 500;
          }
          
          .justification-box {
            background: white;
            border: 1px solid #6B7280;
            border-radius: 8px;
            padding: 20px;
            margin-bottom: 25px;
            box-shadow: 0 2px 6px rgba(0,0,0,0.15);
          }
          .justification-box h3 {
            margin: 0 0 15px 0;
            font-size: 18px;
            font-weight: 600;
            color: #1F2937;
          }
          .justification-content {
            min-height: 100px;
            padding: 15px;
            background: #F3F4F6;
            border-radius: 4px;
            border: 1px solid #9CA3AF;
            font-size: 14px;
            line-height: 1.6;
            color: #374151;
          }
        </style>
        <% @time = Time.zone.now %>
        <% 
          # Handle data as array, ActiveRecord object, or hash
          if data.is_a?(Array) && data.first.is_a?(Hash)
            expense_data = data.first
            expense = Expense.find_by(id: expense_data['id'])
          elsif data.is_a?(Expense)
            expense = data
            expense_data = data.as_json
          elsif data.is_a?(Hash)
            expense_data = data
            expense = Expense.find_by(id: expense_data['id'])
          else
            expense_data = data.as_json
            expense = Expense.find_by(id: expense_data['id'])
          end
          total_credit = expense&.expense_entries&.sum(:credit).to_f.round(2) || 0.0
          total_debit = expense&.expense_entries&.sum(:debit).to_f.round(2) || 0.0
          # Fallback to amount if debit is not available
          if total_debit == 0.0 && expense&.expense_entries&.present?
            total_debit = expense.expense_entries.sum { |e| e.debit.to_f > 0 ? e.debit.to_f : (e.amount.to_f || 0) }.round(2)
          end
        %>
        
                <table style="width:100%; border-collapse:collapse; margin:4px 0 18px 0; border-bottom:1px solid #E5E7EB;">
  <tr>
    <td style="width:34%; vertical-align:middle; padding:10px 12px 12px 10px;"></td>
    <td style="width:32%; vertical-align:middle; text-align:center; padding:10px 8px;">
      <div style="font-size:17px; color:#111827; font-weight:600; letter-spacing:0.2px;">Expense</div>
    </td>
    <td style="width:34%; vertical-align:middle; text-align:right; padding:10px 4px 12px 8px;">
      <div style="font-size:10px; color:#6B7280;">Date &nbsp;<span style="color:#111827; font-weight:600;"><%= @time.strftime("%d/%b/%Y") %></span></div>
      <div style="font-size:10px; color:#6B7280; margin-top:4px;">Time &nbsp;<span style="color:#111827; font-weight:600;"><%= @time.strftime("%I:%M %p") %></span></div>
    </td>
  </tr>
</table>


        <!-- Boxes and Details Section -->
        <table width="100%" cellpadding="0" cellspacing="0" style="margin-bottom: 25px;">
          <tr>
            <!-- Left Column: Expense Details Box -->
            <td width="48%" valign="top" style="padding-right: 15px;">
              <div class="info-box">
                <h3>Expense Details</h3>
                <table width="100%">
                  <tr>
                    <td class="detail-label">Expense Code:</td>
                    <td class="detail-value"><strong><%= expense['code'].presence || 'N/A' %></strong></td>
                  </tr>
                  <% if expense&.supplier.present? %>
                    <tr>
                      <td class="detail-label">Supplier:</td>
                      <td class="detail-value"><%= expense.supplier.name %></td>
                    </tr>
                  <% end %>
                  <% if expense&.expense_type.present? %>
                    <tr>
                      <td class="detail-label">Expense Type:</td>
                      <td class="detail-value"><%= expense.expense_type.title %></td>
                    </tr>
                  <% end %>
                  <tr>
                    <td class="detail-label">Total Credit:</td>
                    <td class="detail-value" style="color: #15803d; font-weight: 700; font-size: 16px;"><%= number_with_delimiter(total_credit) %></td>
                  </tr>
                  <tr>
                    <td class="detail-label">Total Debit:</td>
                    <td class="detail-value" style="color: #b91c1c; font-weight: 700; font-size: 16px;"><%= number_with_delimiter(total_debit) %></td>
                  </tr>
                </table>
              </div>
            </td>
            
            <!-- Right Column: Payment Information Box -->
            <td width="48%" valign="top" style="padding-left: 15px;">
              <div class="info-box">
                <h3>Payment Information</h3>
                <table width="100%">
                  <tr>
                    <td class="detail-label">Report Date & Time:</td>
                    <td class="detail-value"><%= expense['created_at'].present? ? Time.zone.parse(expense['created_at'].to_s).strftime('%B %d, %Y') : 'N/A' %></td>
                  </tr>
                  <tr>
                    <td class="detail-label">Total Entries:</td>
                    <td class="detail-value" style="font-weight: 700; color: #4B5563;"><%= expense&.expense_entries&.count || 0 %> entries</td>
                  </tr>
                </table>
              </div>
            </td>
          </tr>
        </table>

        <div style="margin-bottom: 30px;">
          <table class="custom-table" style="width: 100%; border-collapse: collapse; background: white; box-shadow: 0 2px 8px rgba(0,0,0,0.1); border-radius: 6px; overflow: hidden;">
            <thead class="t_bg">
              <tr>
                <th class="text-center" style="padding: 15px 12px; font-weight: 600; font-size: 13px; text-transform: uppercase; letter-spacing: 0.5px;">#</th>
                <th class="text-center" style="padding: 15px 12px; font-weight: 600; font-size: 13px; text-transform: uppercase; letter-spacing: 0.5px;">Expense Type</th>
                <th class="text-center" style="padding: 15px 12px; font-weight: 600; font-size: 13px; text-transform: uppercase; letter-spacing: 0.5px;">Account</th>
                <th class="text-center" style="padding: 15px 12px; font-weight: 600; font-size: 13px; text-transform: uppercase; letter-spacing: 0.5px;">Comment</th>
                <th class="text-center" style="padding: 15px 12px; font-weight: 600; font-size: 13px; text-transform: uppercase; letter-spacing: 0.5px;">Credit</th>
                <th class="text-center" style="padding: 15px 12px; font-weight: 600; font-size: 13px; text-transform: uppercase; letter-spacing: 0.5px;">Debit</th>
              </tr>
            </thead>
            <tbody>
              <% entry_count = 0 %>
              <% expense&.expense_entries&.each do |entry| %>
                <% entry_count += 1 %>
                <% entry_debit = entry.debit.to_f > 0 ? entry.debit.to_f : (entry.amount.to_f || 0) %>
                <tr style="border-bottom: 1px solid #e9ecef;">
                  <td class="text-center" style="padding: 12px; font-size: 13px; color: #374151; font-weight: 600;"><%= entry_count %></td>
                  <td class="text-center" style="padding: 12px; font-size: 13px; color: #111827; font-weight: 600;"><%= entry.expense_type&.title || 'N/A' %></td>
                  <td class="text-center" style="padding: 12px; font-size: 13px; color: #111827;"><%= entry.account&.title || 'N/A' %></td>
                  <td class="text-center" style="padding: 12px; font-size: 13px; color: #4B5563;"><%= entry.comment.presence || '<span style="color: #6B7280; font-style: italic;">No comment</span>'.html_safe %></td>
                  <td class="text-center" style="padding: 12px; font-size: 13px; color: #15803d; font-weight: 600;"><%= entry.credit.to_f > 0 ? number_with_delimiter(entry.credit.to_f.round(2)) : '-' %></td>
                  <td class="text-center" style="padding: 12px; font-size: 13px; color: #b91c1c; font-weight: 600;"><%= entry_debit > 0 ? number_with_delimiter(entry_debit.round(2)) : '-' %></td>
                </tr>
              <% end %>
              <tr style="font-weight: 700; background-color: #E5E7EB;">
                <td colspan="4" class="text-center" style="padding: 15px 12px; text-align: right; padding-right: 20px; font-size: 14px; color: #111827;">TOTAL</td>
                <td class="text-center" style="padding: 15px 12px; font-size: 16px; color: #15803d;"><%= number_with_delimiter(total_credit) %></td>
                <td class="text-center" style="padding: 15px 12px; font-size: 16px; color: #b91c1c;"><%= number_with_delimiter(total_debit) %></td>
              </tr>
            </tbody>
          </table>


        <!-- Justification/Comments Section -->
        <div class="justification-box">
          <h3>Justification / Comments</h3>
          <div class="justification-content">
            <%= expense_data['comment'].presence || '<span style="color: #6B7280; font-style: italic;">No comments or justification provided for this expense.</span>'.html_safe %>
          </div>
        </div>
      HTML
    },

    # ---------------- Call Logs ----------------
    {
      title: "call_logs pdf for index",
      table_name: "call_logs",
      method_name: "index",
      extra_settings: { header: true, footer: true, page_size: "A4", orientation: "Landscape" }.to_json,
      content: <<~HTML
        <% @time = Time.zone.now %>
                <table style="width:100%; border-collapse:collapse; margin:4px 0 18px 0; border-bottom:1px solid #E5E7EB;">
  <tr>
    <td style="width:34%; vertical-align:middle; padding:10px 12px 12px 10px;"></td>
    <td style="width:32%; vertical-align:middle; text-align:center; padding:10px 8px;">
      <div style="font-size:17px; color:#111827; font-weight:600; letter-spacing:0.2px;">Call Logs</div>
    </td>
    <td style="width:34%; vertical-align:middle; text-align:right; padding:10px 4px 12px 8px;">
      <div style="font-size:10px; color:#6B7280;">Date &nbsp;<span style="color:#111827; font-weight:600;"><%= @time.strftime("%d/%b/%Y") %></span></div>
      <div style="font-size:10px; color:#6B7280; margin-top:4px;">Time &nbsp;<span style="color:#111827; font-weight:600;"><%= @time.strftime("%I:%M %p") %></span></div>
    </td>
  </tr>
</table>


        <div>
          <table class="custom-table">
            <thead class="t_bg">
              <tr>
                <th class="text-center">ID</th>
                <th class="text-center">Caller</th>
                <th class="text-center">Phone</th>
                <th class="text-center">Type</th>
                <th class="text-center">Duration (s)</th>
                <th class="text-center">Called At</th>
                <th class="text-center">Logged By</th>
                <th class="text-center">Contact</th>
                <th class="text-center">Notes</th>
              </tr>
            </thead>
            <tbody>
              <% data.each do |it| %>
                <% called_txt = ''
                   if it['called_at'].present?
                     dt = it['called_at']
                     t = dt.is_a?(String) ? Time.zone.parse(dt) : dt
                     called_txt = t.respond_to?(:strftime) ? t.strftime('%d-%b-%y %I:%M %p') : dt.to_s
                   end
                %>
                <tr>
                  <td class="text-center" width="50"><%= it['id'] %></td>
                  <td class="text-center"><%= it['caller_name'] %></td>
                  <td class="text-center"><%= it['phone_number'] %></td>
                  <td class="text-center"><%= it['call_type'].to_s.humanize %></td>
                  <td class="text-center"><%= it['duration'] %></td>
                  <td class="text-center"><%= called_txt %></td>
                  <td class="text-center"><%= it.dig('user', 'name').presence || it['user_id'] %></td>
                  <td class="text-center"><%= it.dig('sys_user', 'name').presence || it['sys_user_id'] %></td>
                  <td class="text-left" style="max-width: 200px; word-wrap: break-word; font-size: 9px;"><%= it['notes'] %></td>
                </tr>
              <% end %>
            </tbody>
          </table>

      HTML
    },
    {
      title: "call_logs pdf for show",
      table_name: "call_logs",
      method_name: "show",
      extra_settings: { header: true, footer: true, page_size: "A4", orientation: "Portrait" }.to_json,
      content: <<~HTML
        <% @time = Time.zone.now %>
        <% it = data.is_a?(Array) ? data.first : data %>
                <table style="width:100%; border-collapse:collapse; margin:4px 0 18px 0; border-bottom:1px solid #E5E7EB;">
  <tr>
    <td style="width:34%; vertical-align:middle; padding:10px 12px 12px 10px;"></td>
    <td style="width:32%; vertical-align:middle; text-align:center; padding:10px 8px;">
      <div style="font-size:17px; color:#111827; font-weight:600; letter-spacing:0.2px;">Call Log Detail</div>
    </td>
    <td style="width:34%; vertical-align:middle; text-align:right; padding:10px 4px 12px 8px;">
      <div style="font-size:10px; color:#6B7280;">Date &nbsp;<span style="color:#111827; font-weight:600;"><%= @time.strftime("%d/%b/%Y") %></span></div>
      <div style="font-size:10px; color:#6B7280; margin-top:4px;">Time &nbsp;<span style="color:#111827; font-weight:600;"><%= @time.strftime("%I:%M %p") %></span></div>
    </td>
  </tr>
</table>


        <div>
          <table class="custom-table">
            <tbody>
              <tr><th class="t_one">ID</th><td><%= it['id'] %></td></tr>
              <tr><th class="t_one">Caller</th><td><%= it['caller_name'] %></td></tr>
              <tr><th class="t_one">Phone</th><td><%= it['phone_number'] %></td></tr>
              <tr><th class="t_one">Type</th><td><%= it['call_type'].to_s.humanize %></td></tr>
              <tr><th class="t_one">Duration (s)</th><td><%= it['duration'] %></td></tr>
              <tr><th class="t_one">Called At</th>
                <td>
                  <% if it['called_at'].present? %>
                    <% dt = it['called_at'] %>
                    <% t = dt.is_a?(String) ? Time.zone.parse(dt) : dt %>
                    <%= t.respond_to?(:strftime) ? t.strftime('%d-%b-%y %I:%M %p') : dt.to_s %>
                  <% end %>
                </td></tr>
              <tr><th class="t_one">Logged By</th><td><%= it.dig('user', 'name').presence || it['user_id'] %></td></tr>
              <tr><th class="t_one">Contact</th><td><%= it.dig('sys_user', 'name').presence || it['sys_user_id'] %></td></tr>
              <tr><th class="t_one">Notes</th><td><%= it['notes'] %></td></tr>
            </tbody>
          </table>

      HTML
    },
    {
      title: "call_logs pdf summary by type",
      table_name: "call_logs",
      method_name: "index",
      extra_settings: { header: true, footer: true, page_size: "A4", orientation: "Portrait" }.to_json,
      content: <<~HTML
        <% @time = Time.zone.now %>
        <% by_type = data.group_by { |r| r['call_type'].to_s } %>
                <table style="width:100%; border-collapse:collapse; margin:4px 0 18px 0; border-bottom:1px solid #E5E7EB;">
  <tr>
    <td style="width:34%; vertical-align:middle; padding:10px 12px 12px 10px;"></td>
    <td style="width:32%; vertical-align:middle; text-align:center; padding:10px 8px;">
      <div style="font-size:17px; color:#111827; font-weight:600; letter-spacing:0.2px;">Call Logs - Summary by Type</div>
    </td>
    <td style="width:34%; vertical-align:middle; text-align:right; padding:10px 4px 12px 8px;">
      <div style="font-size:10px; color:#6B7280;">Date &nbsp;<span style="color:#111827; font-weight:600;"><%= @time.strftime("%d/%b/%Y") %></span></div>
      <div style="font-size:10px; color:#6B7280; margin-top:4px;">Time &nbsp;<span style="color:#111827; font-weight:600;"><%= @time.strftime("%I:%M %p") %></span></div>
    </td>
  </tr>
</table>


        <div>
          <table class="custom-table">
            <thead class="t_bg">
              <tr>
                <th class="text-center">Type</th>
                <th class="text-center">Count</th>
                <th class="text-center">Total Duration (s)</th>
                <th class="text-center">Avg Duration (s)</th>
              </tr>
            </thead>
            <tbody>
              <% by_type.each do |type, rows| %>
                <% total_dur = rows.sum { |r| r['duration'].to_i } %>
                <% avg_dur = rows.empty? ? 0 : (total_dur.to_f / rows.size).round(1) %>
                <tr>
                  <td class="text-center"><%= type.humanize %></td>
                  <td class="text-center"><%= rows.size %></td>
                  <td class="text-center"><%= total_dur %></td>
                  <td class="text-center"><%= avg_dur %></td>
                </tr>
              <% end %>
            </tbody>
          </table>

      HTML
    },
    {
      title: "Inward without Racking pdf for index",
      table_name: "order_inwards",
      method_name: "index",
      extra_settings: { header: true, footer: true, page_size: "A4", orientation: "Landscape" }.to_json,
      content: <<~HTML
        <% @time = Time.zone.now %>
        <% @total = 0 %>
                <table style="width:100%; border-collapse:collapse; margin:4px 0 18px 0; border-bottom:1px solid #E5E7EB;">
  <tr>
    <td style="width:34%; vertical-align:middle; padding:10px 12px 12px 10px;"></td>
    <td style="width:32%; vertical-align:middle; text-align:center; padding:10px 8px;">
      <div style="font-size:17px; color:#111827; font-weight:600; letter-spacing:0.2px;">Inward without Racking (Gate Entries)</div>
    </td>
    <td style="width:34%; vertical-align:middle; text-align:right; padding:10px 4px 12px 8px;">
      <div style="font-size:10px; color:#6B7280;">Date &nbsp;<span style="color:#111827; font-weight:600;"><%= @time.strftime("%d/%b/%Y") %></span></div>
      <div style="font-size:10px; color:#6B7280; margin-top:4px;">Time &nbsp;<span style="color:#111827; font-weight:600;"><%= @time.strftime("%I:%M %p") %></span></div>
    </td>
  </tr>
</table>


        <div>
          <table class="custom-table">
            <thead class="t_bg">
              <tr>
                <th class="text-center">Voucher</th>
                <th class="text-center">Date</th>
                <th class="text-center">Party</th>
                <th class="text-center">Product</th>
                <th class="text-center">Marka</th>
                <th class="text-center">Builty No</th>
                <th class="text-center">Vehicle</th>
                <th class="text-center">Challan</th>
                <th class="text-center">Quantity</th>
              </tr>
            </thead>
            <tbody>
              <% data.each do |it| %>
                <% lines = it['order_inward_items'].presence || [{}] %>
                <% lines.each_with_index do |line, line_index| %>
                  <% @total += (line['quantity']).to_f %>
                  <tr>
                  <td class="text-center"><%= line_index.zero? ? it['id'] : '' %></td>
                  <td class="text-center"><% if line_index.zero? %><%= it['created_at'].present? ? Time.zone.parse(it['created_at'].to_s).strftime('%d-%b-%y') : '' %><% end %></td>
                  <td class="text-center urdu-font"><%= line_index.zero? ? (it['sys_user'] && it['sys_user']['name']) : '' %></td>
                  <td class="text-center urdu-font"><%= line['product'] && line['product']['title'] %></td>
                  <td class="text-center"><%= line['marka'] %></td>
                  <td class="text-center"><%= line['builty_no'] %></td>
                  <td class="text-center"><%= line['vehicle_no'] %></td>
                  <td class="text-center"><%= line['challan_no'] %></td>
                  <td class="text-center"><%= line['quantity'] %></td>
                  </tr>
                <% end %>
              <% end %>
              <tr class="t_bg">
                <td></td>
                <td></td>
                <td></td>
                <td></td>
                <td></td>
                <td></td>
                <td></td>
                <td></td>
                <td class="text-center"><b>Total</b></td>

              </tr>
            </tbody>
          </table>

      HTML
    },
    {
      title: "Inward without Racking pdf for show",
      table_name: "order_inwards",
      method_name: "show",
      extra_settings: { header: true, footer: true, page_size: "A4", orientation: "Landscape" }.to_json,
      content: <<~HTML
        <% @time = Time.zone.now %>
        <% @total = 0 %>
                <table style="width:100%; border-collapse:collapse; margin:4px 0 18px 0; border-bottom:1px solid #E5E7EB;">
  <tr>
    <td style="width:34%; vertical-align:middle; padding:10px 12px 12px 10px;"></td>
    <td style="width:32%; vertical-align:middle; text-align:center; padding:10px 8px;">
      <div style="font-size:17px; color:#111827; font-weight:600; letter-spacing:0.2px;">Inward without Racking (Gate Entries)</div>
    </td>
    <td style="width:34%; vertical-align:middle; text-align:right; padding:10px 4px 12px 8px;">
      <div style="font-size:10px; color:#6B7280;">Date &nbsp;<span style="color:#111827; font-weight:600;"><%= @time.strftime("%d/%b/%Y") %></span></div>
      <div style="font-size:10px; color:#6B7280; margin-top:4px;">Time &nbsp;<span style="color:#111827; font-weight:600;"><%= @time.strftime("%I:%M %p") %></span></div>
    </td>
  </tr>
</table>


        <div>
          <table class="custom-table">
            <thead class="t_bg">
              <tr>
                <th class="text-center">Voucher</th>
                <th class="text-center">Date</th>
                <th class="text-center">Party</th>
                <th class="text-center">Product</th>
                <th class="text-center">Marka</th>
                <th class="text-center">Builty No</th>
                <th class="text-center">Vehicle</th>
                <th class="text-center">Challan</th>
                <th class="text-center">Quantity</th>
              </tr>
            </thead>
            <tbody>
              <% data.each do |it| %>
                <% lines = it['order_inward_items'].presence || [{}] %>
                <% lines.each_with_index do |line, line_index| %>
                  <% @total += (line['quantity']).to_f %>
                  <tr>
                  <td class="text-center"><%= line_index.zero? ? it['id'] : '' %></td>
                  <td class="text-center"><% if line_index.zero? %><%= it['created_at'].present? ? Time.zone.parse(it['created_at'].to_s).strftime('%d-%b-%y') : '' %><% end %></td>
                  <td class="text-center urdu-font"><%= line_index.zero? ? (it['sys_user'] && it['sys_user']['name']) : '' %></td>
                  <td class="text-center urdu-font"><%= line['product'] && line['product']['title'] %></td>
                  <td class="text-center"><%= line['marka'] %></td>
                  <td class="text-center"><%= line['builty_no'] %></td>
                  <td class="text-center"><%= line['vehicle_no'] %></td>
                  <td class="text-center"><%= line['challan_no'] %></td>
                  <td class="text-center"><%= line['quantity'] %></td>
                  </tr>
                <% end %>
              <% end %>
              <tr class="t_bg">
                <td></td>
                <td></td>
                <td></td>
                <td></td>
                <td></td>
                <td></td>
                <td></td>
                <td></td>
                <td class="text-center"><b>Total</b></td>

              </tr>
            </tbody>
          </table>

      HTML
    },
    {
      title: "Outward without Racking pdf for index",
      table_name: "order_outwards",
      method_name: "index",
      extra_settings: { header: true, footer: true, page_size: "A4", orientation: "Landscape" }.to_json,
      content: <<~HTML
        <% @time = Time.zone.now %>
        <% @total = 0 %>
                <table style="width:100%; border-collapse:collapse; margin:4px 0 18px 0; border-bottom:1px solid #E5E7EB;">
  <tr>
    <td style="width:34%; vertical-align:middle; padding:10px 12px 12px 10px;"></td>
    <td style="width:32%; vertical-align:middle; text-align:center; padding:10px 8px;">
      <div style="font-size:17px; color:#111827; font-weight:600; letter-spacing:0.2px;">Outward without Racking (Gate Passes)</div>
    </td>
    <td style="width:34%; vertical-align:middle; text-align:right; padding:10px 4px 12px 8px;">
      <div style="font-size:10px; color:#6B7280;">Date &nbsp;<span style="color:#111827; font-weight:600;"><%= @time.strftime("%d/%b/%Y") %></span></div>
      <div style="font-size:10px; color:#6B7280; margin-top:4px;">Time &nbsp;<span style="color:#111827; font-weight:600;"><%= @time.strftime("%I:%M %p") %></span></div>
    </td>
  </tr>
</table>


        <div>
          <table class="custom-table">
            <thead class="t_bg">
              <tr>
                <th class="text-center">Voucher</th>
                <th class="text-center">Date</th>
                <th class="text-center">Party</th>
                <th class="text-center">Product</th>
                <th class="text-center">Marka</th>
                <th class="text-center">Challan</th>
                <th class="text-center">Builty No</th>
                <th class="text-center">Vehicle</th>
                <th class="text-center">Quantity</th>
              </tr>
            </thead>
            <tbody>
              <% data.each do |it| %>
                <% lines = it['order_outward_items'].presence || [{}] %>
                <% lines.each_with_index do |line, line_index| %>
                  <% @total += (line['quantity']).to_f %>
                  <tr>
                  <td class="text-center"><%= line_index.zero? ? it['id'] : '' %></td>
                  <td class="text-center"><% if line_index.zero? %><%= it['created_at'].present? ? Time.zone.parse(it['created_at'].to_s).strftime('%d-%b-%y') : '' %><% end %></td>
                  <td class="text-center urdu-font"><%= line_index.zero? ? (it['sys_user'] && it['sys_user']['name']) : '' %></td>
                  <td class="text-center urdu-font"><%= line['product'] && line['product']['title'] %></td>
                  <td class="text-center"><%= line['marka'] %></td>
                  <td class="text-center"><%= line['challan_no'] %></td>
                  <td class="text-center"><%= line['builty_no'] %></td>
                  <td class="text-center"><%= line['vehicle_no'] %></td>
                  <td class="text-center"><%= line['quantity'] %></td>
                  </tr>
                <% end %>
              <% end %>
              <tr class="t_bg">
                <td></td>
                <td></td>
                <td></td>
                <td></td>
                <td></td>
                <td></td>
                <td></td>
                <td></td>
                <td class="text-center"><b>Total</b></td>

              </tr>
            </tbody>
          </table>

      HTML
    },
    {
      title: "Outward without Racking pdf for show",
      table_name: "order_outwards",
      method_name: "show",
      extra_settings: { header: true, footer: true, page_size: "A4", orientation: "Landscape" }.to_json,
      content: <<~HTML
        <% @time = Time.zone.now %>
        <% @total = 0 %>
                <table style="width:100%; border-collapse:collapse; margin:4px 0 18px 0; border-bottom:1px solid #E5E7EB;">
  <tr>
    <td style="width:34%; vertical-align:middle; padding:10px 12px 12px 10px;"></td>
    <td style="width:32%; vertical-align:middle; text-align:center; padding:10px 8px;">
      <div style="font-size:17px; color:#111827; font-weight:600; letter-spacing:0.2px;">Outward without Racking (Gate Passes)</div>
    </td>
    <td style="width:34%; vertical-align:middle; text-align:right; padding:10px 4px 12px 8px;">
      <div style="font-size:10px; color:#6B7280;">Date &nbsp;<span style="color:#111827; font-weight:600;"><%= @time.strftime("%d/%b/%Y") %></span></div>
      <div style="font-size:10px; color:#6B7280; margin-top:4px;">Time &nbsp;<span style="color:#111827; font-weight:600;"><%= @time.strftime("%I:%M %p") %></span></div>
    </td>
  </tr>
</table>


        <div>
          <table class="custom-table">
            <thead class="t_bg">
              <tr>
                <th class="text-center">Voucher</th>
                <th class="text-center">Date</th>
                <th class="text-center">Party</th>
                <th class="text-center">Product</th>
                <th class="text-center">Marka</th>
                <th class="text-center">Challan</th>
                <th class="text-center">Builty No</th>
                <th class="text-center">Vehicle</th>
                <th class="text-center">Quantity</th>
              </tr>
            </thead>
            <tbody>
              <% data.each do |it| %>
                <% lines = it['order_outward_items'].presence || [{}] %>
                <% lines.each_with_index do |line, line_index| %>
                  <% @total += (line['quantity']).to_f %>
                  <tr>
                  <td class="text-center"><%= line_index.zero? ? it['id'] : '' %></td>
                  <td class="text-center"><% if line_index.zero? %><%= it['created_at'].present? ? Time.zone.parse(it['created_at'].to_s).strftime('%d-%b-%y') : '' %><% end %></td>
                  <td class="text-center urdu-font"><%= line_index.zero? ? (it['sys_user'] && it['sys_user']['name']) : '' %></td>
                  <td class="text-center urdu-font"><%= line['product'] && line['product']['title'] %></td>
                  <td class="text-center"><%= line['marka'] %></td>
                  <td class="text-center"><%= line['challan_no'] %></td>
                  <td class="text-center"><%= line['builty_no'] %></td>
                  <td class="text-center"><%= line['vehicle_no'] %></td>
                  <td class="text-center"><%= line['quantity'] %></td>
                  </tr>
                <% end %>
              <% end %>
              <tr class="t_bg">
                <td></td>
                <td></td>
                <td></td>
                <td></td>
                <td></td>
                <td></td>
                <td></td>
                <td></td>
                <td class="text-center"><b>Total</b></td>

              </tr>
            </tbody>
          </table>

      HTML
    },
    {
      title: "Inward with Racking pdf for index",
      table_name: "cold_storage_inwards",
      method_name: "index",
      extra_settings: { header: true, footer: true, page_size: "A4", orientation: "Landscape" }.to_json,
      content: <<~HTML
        <% @time = Time.zone.now %>
        <% @total = 0 %>
                <table style="width:100%; border-collapse:collapse; margin:4px 0 18px 0; border-bottom:1px solid #E5E7EB;">
  <tr>
    <td style="width:34%; vertical-align:middle; padding:10px 12px 12px 10px;"></td>
    <td style="width:32%; vertical-align:middle; text-align:center; padding:10px 8px;">
      <div style="font-size:17px; color:#111827; font-weight:600; letter-spacing:0.2px;">Inward with Racking (Storage Receipts)</div>
    </td>
    <td style="width:34%; vertical-align:middle; text-align:right; padding:10px 4px 12px 8px;">
      <div style="font-size:10px; color:#6B7280;">Date &nbsp;<span style="color:#111827; font-weight:600;"><%= @time.strftime("%d/%b/%Y") %></span></div>
      <div style="font-size:10px; color:#6B7280; margin-top:4px;">Time &nbsp;<span style="color:#111827; font-weight:600;"><%= @time.strftime("%I:%M %p") %></span></div>
    </td>
  </tr>
</table>


        <div>
          <table class="custom-table">
            <thead class="t_bg">
              <tr>
                <th class="text-center">Voucher</th>
                <th class="text-center">Date</th>
                <th class="text-center">Party</th>
                <th class="text-center">Product</th>
                <th class="text-center">Marka</th>
                <th class="text-center">Challan</th>
                <th class="text-center">Room</th>
                <th class="text-center">Rack</th>
                <th class="text-center">Stock</th>
                <th class="text-center">Still Held</th>
                <th class="text-center">Rent</th>
                <th class="text-center">Rent Bill</th>
              </tr>
            </thead>
            <tbody>
              <% data.each do |it| %>
                <% lines = it['cold_storage_inward_items'].presence || [{}] %>
                <% lines.each_with_index do |line, line_index| %>
                  <% @total += (line['stock_qty']).to_f %>
                  <tr>
                  <td class="text-center"><%= line_index.zero? ? it['id'] : '' %></td>
                  <td class="text-center"><% if line_index.zero? %><%= it['created_at'].present? ? Time.zone.parse(it['created_at'].to_s).strftime('%d-%b-%y') : '' %><% end %></td>
                  <td class="text-center urdu-font"><%= line_index.zero? ? (it['sys_user'] && it['sys_user']['name']) : '' %></td>
                  <td class="text-center urdu-font"><%= line['product'] && line['product']['title'] %></td>
                  <td class="text-center"><%= line['marka'] %></td>
                  <td class="text-center"><%= line['challan_no'] %></td>
                  <td class="text-center"><%= line['room_no'] %></td>
                  <td class="text-center"><%= line['rack_no'] %></td>
                  <td class="text-center"><%= line['stock_qty'] %></td>
                  <td class="text-center"><%= line['balance_qty'] %></td>
                  <td class="text-center"><%= line['rent_pandri'] %></td>
                  <td class="text-center"><%= line['total_pandri_bill'] %></td>
                  </tr>
                <% end %>
              <% end %>
              <tr class="t_bg">
                <td></td>
                <td></td>
                <td></td>
                <td></td>
                <td></td>
                <td></td>
                <td></td>
                <td></td>
                <td class="text-center"><b>Total</b></td>
                <td></td>
                <td></td>
                <td></td>
              </tr>
            </tbody>
          </table>

      HTML
    },
    {
      title: "Inward with Racking pdf for show",
      table_name: "cold_storage_inwards",
      method_name: "show",
      extra_settings: { header: true, footer: true, page_size: "A4", orientation: "Landscape" }.to_json,
      content: <<~HTML
        <% @time = Time.zone.now %>
        <% @total = 0 %>
                <table style="width:100%; border-collapse:collapse; margin:4px 0 18px 0; border-bottom:1px solid #E5E7EB;">
  <tr>
    <td style="width:34%; vertical-align:middle; padding:10px 12px 12px 10px;"></td>
    <td style="width:32%; vertical-align:middle; text-align:center; padding:10px 8px;">
      <div style="font-size:17px; color:#111827; font-weight:600; letter-spacing:0.2px;">Inward with Racking (Storage Receipts)</div>
    </td>
    <td style="width:34%; vertical-align:middle; text-align:right; padding:10px 4px 12px 8px;">
      <div style="font-size:10px; color:#6B7280;">Date &nbsp;<span style="color:#111827; font-weight:600;"><%= @time.strftime("%d/%b/%Y") %></span></div>
      <div style="font-size:10px; color:#6B7280; margin-top:4px;">Time &nbsp;<span style="color:#111827; font-weight:600;"><%= @time.strftime("%I:%M %p") %></span></div>
    </td>
  </tr>
</table>


        <div>
          <table class="custom-table">
            <thead class="t_bg">
              <tr>
                <th class="text-center">Voucher</th>
                <th class="text-center">Date</th>
                <th class="text-center">Party</th>
                <th class="text-center">Product</th>
                <th class="text-center">Marka</th>
                <th class="text-center">Challan</th>
                <th class="text-center">Room</th>
                <th class="text-center">Rack</th>
                <th class="text-center">Stock</th>
                <th class="text-center">Still Held</th>
                <th class="text-center">Rent</th>
                <th class="text-center">Rent Bill</th>
              </tr>
            </thead>
            <tbody>
              <% data.each do |it| %>
                <% lines = it['cold_storage_inward_items'].presence || [{}] %>
                <% lines.each_with_index do |line, line_index| %>
                  <% @total += (line['stock_qty']).to_f %>
                  <tr>
                  <td class="text-center"><%= line_index.zero? ? it['id'] : '' %></td>
                  <td class="text-center"><% if line_index.zero? %><%= it['created_at'].present? ? Time.zone.parse(it['created_at'].to_s).strftime('%d-%b-%y') : '' %><% end %></td>
                  <td class="text-center urdu-font"><%= line_index.zero? ? (it['sys_user'] && it['sys_user']['name']) : '' %></td>
                  <td class="text-center urdu-font"><%= line['product'] && line['product']['title'] %></td>
                  <td class="text-center"><%= line['marka'] %></td>
                  <td class="text-center"><%= line['challan_no'] %></td>
                  <td class="text-center"><%= line['room_no'] %></td>
                  <td class="text-center"><%= line['rack_no'] %></td>
                  <td class="text-center"><%= line['stock_qty'] %></td>
                  <td class="text-center"><%= line['balance_qty'] %></td>
                  <td class="text-center"><%= line['rent_pandri'] %></td>
                  <td class="text-center"><%= line['total_pandri_bill'] %></td>
                  </tr>
                <% end %>
              <% end %>
              <tr class="t_bg">
                <td></td>
                <td></td>
                <td></td>
                <td></td>
                <td></td>
                <td></td>
                <td></td>
                <td></td>
                <td class="text-center"><b>Total</b></td>
                <td></td>
                <td></td>
                <td></td>
              </tr>
            </tbody>
          </table>

      HTML
    },
    {
      title: "Outward with Racking pdf for index",
      table_name: "cold_storage_outwards",
      method_name: "index",
      extra_settings: { header: true, footer: true, page_size: "A4", orientation: "Landscape" }.to_json,
      content: <<~HTML
        <% @time = Time.zone.now %>
        <% @total = 0 %>
                <table style="width:100%; border-collapse:collapse; margin:4px 0 18px 0; border-bottom:1px solid #E5E7EB;">
  <tr>
    <td style="width:34%; vertical-align:middle; padding:10px 12px 12px 10px;"></td>
    <td style="width:32%; vertical-align:middle; text-align:center; padding:10px 8px;">
      <div style="font-size:17px; color:#111827; font-weight:600; letter-spacing:0.2px;">Outward with Racking (Storage Issues)</div>
    </td>
    <td style="width:34%; vertical-align:middle; text-align:right; padding:10px 4px 12px 8px;">
      <div style="font-size:10px; color:#6B7280;">Date &nbsp;<span style="color:#111827; font-weight:600;"><%= @time.strftime("%d/%b/%Y") %></span></div>
      <div style="font-size:10px; color:#6B7280; margin-top:4px;">Time &nbsp;<span style="color:#111827; font-weight:600;"><%= @time.strftime("%I:%M %p") %></span></div>
    </td>
  </tr>
</table>


        <div>
          <table class="custom-table">
            <thead class="t_bg">
              <tr>
                <th class="text-center">Voucher</th>
                <th class="text-center">Date</th>
                <th class="text-center">Party</th>
                <th class="text-center">Product</th>
                <th class="text-center">Marka</th>
                <th class="text-center">Challan</th>
                <th class="text-center">Room</th>
                <th class="text-center">Rack</th>
                <th class="text-center">Stock Out</th>
                <th class="text-center">Days</th>
                <th class="text-center">Periods</th>
                <th class="text-center">Rent</th>
                <th class="text-center">Rent Bill</th>
              </tr>
            </thead>
            <tbody>
              <% data.each do |it| %>
                <% lines = it['cold_storage_outward_items'].presence || [{}] %>
                <% lines.each_with_index do |line, line_index| %>
                  <% @total += (line['stock_qty']).to_f %>
                  <tr>
                  <td class="text-center"><%= line_index.zero? ? it['id'] : '' %></td>
                  <td class="text-center"><% if line_index.zero? %><%= it['created_at'].present? ? Time.zone.parse(it['created_at'].to_s).strftime('%d-%b-%y') : '' %><% end %></td>
                  <td class="text-center urdu-font"><%= line_index.zero? ? (it['sys_user'] && it['sys_user']['name']) : '' %></td>
                  <td class="text-center urdu-font"><%= line['product'] && line['product']['title'] %></td>
                  <td class="text-center"><%= line['marka'] %></td>
                  <td class="text-center"><%= line['challan_no'] %></td>
                  <td class="text-center"><%= line['room_no'] %></td>
                  <td class="text-center"><%= line['rack_no'] %></td>
                  <td class="text-center"><%= line['stock_qty'] %></td>
                  <td class="text-center"><%= line['billing_days'] %></td>
                  <td class="text-center"><%= line['panelty_pandri'] %></td>
                  <td class="text-center"><%= line['rent_pandri'] %></td>
                  <td class="text-center"><%= line['total_pandri_bill'] %></td>
                  </tr>
                <% end %>
              <% end %>
              <tr class="t_bg">
                <td></td>
                <td></td>
                <td></td>
                <td></td>
                <td></td>
                <td></td>
                <td></td>
                <td></td>
                <td class="text-center"><b>Total</b></td>
                <td></td>
                <td></td>
                <td></td>
                <td></td>
              </tr>
            </tbody>
          </table>

      HTML
    },
    {
      title: "Outward with Racking pdf for show",
      table_name: "cold_storage_outwards",
      method_name: "show",
      extra_settings: { header: true, footer: true, page_size: "A4", orientation: "Landscape" }.to_json,
      content: <<~HTML
        <% @time = Time.zone.now %>
        <% @total = 0 %>
                <table style="width:100%; border-collapse:collapse; margin:4px 0 18px 0; border-bottom:1px solid #E5E7EB;">
  <tr>
    <td style="width:34%; vertical-align:middle; padding:10px 12px 12px 10px;"></td>
    <td style="width:32%; vertical-align:middle; text-align:center; padding:10px 8px;">
      <div style="font-size:17px; color:#111827; font-weight:600; letter-spacing:0.2px;">Outward with Racking (Storage Issues)</div>
    </td>
    <td style="width:34%; vertical-align:middle; text-align:right; padding:10px 4px 12px 8px;">
      <div style="font-size:10px; color:#6B7280;">Date &nbsp;<span style="color:#111827; font-weight:600;"><%= @time.strftime("%d/%b/%Y") %></span></div>
      <div style="font-size:10px; color:#6B7280; margin-top:4px;">Time &nbsp;<span style="color:#111827; font-weight:600;"><%= @time.strftime("%I:%M %p") %></span></div>
    </td>
  </tr>
</table>


        <div>
          <table class="custom-table">
            <thead class="t_bg">
              <tr>
                <th class="text-center">Voucher</th>
                <th class="text-center">Date</th>
                <th class="text-center">Party</th>
                <th class="text-center">Product</th>
                <th class="text-center">Marka</th>
                <th class="text-center">Challan</th>
                <th class="text-center">Room</th>
                <th class="text-center">Rack</th>
                <th class="text-center">Stock Out</th>
                <th class="text-center">Days</th>
                <th class="text-center">Periods</th>
                <th class="text-center">Rent</th>
                <th class="text-center">Rent Bill</th>
              </tr>
            </thead>
            <tbody>
              <% data.each do |it| %>
                <% lines = it['cold_storage_outward_items'].presence || [{}] %>
                <% lines.each_with_index do |line, line_index| %>
                  <% @total += (line['stock_qty']).to_f %>
                  <tr>
                  <td class="text-center"><%= line_index.zero? ? it['id'] : '' %></td>
                  <td class="text-center"><% if line_index.zero? %><%= it['created_at'].present? ? Time.zone.parse(it['created_at'].to_s).strftime('%d-%b-%y') : '' %><% end %></td>
                  <td class="text-center urdu-font"><%= line_index.zero? ? (it['sys_user'] && it['sys_user']['name']) : '' %></td>
                  <td class="text-center urdu-font"><%= line['product'] && line['product']['title'] %></td>
                  <td class="text-center"><%= line['marka'] %></td>
                  <td class="text-center"><%= line['challan_no'] %></td>
                  <td class="text-center"><%= line['room_no'] %></td>
                  <td class="text-center"><%= line['rack_no'] %></td>
                  <td class="text-center"><%= line['stock_qty'] %></td>
                  <td class="text-center"><%= line['billing_days'] %></td>
                  <td class="text-center"><%= line['panelty_pandri'] %></td>
                  <td class="text-center"><%= line['rent_pandri'] %></td>
                  <td class="text-center"><%= line['total_pandri_bill'] %></td>
                  </tr>
                <% end %>
              <% end %>
              <tr class="t_bg">
                <td></td>
                <td></td>
                <td></td>
                <td></td>
                <td></td>
                <td></td>
                <td></td>
                <td></td>
                <td class="text-center"><b>Total</b></td>
                <td></td>
                <td></td>
                <td></td>
                <td></td>
              </tr>
            </tbody>
          </table>

      HTML
    },

    # ---------------- Sales Invoices (Taxi / voucher headers) ----------------
    {
      title: "sales_invoices pdf for index",
      table_name: "sales_invoices",
      method_name: "index",
      extra_settings: { header: true, footer: true, page_size: "A4", orientation: "Landscape" }.to_json,
      content: <<~'HTML'
        <% @time = Time.zone.now %>
        <div id="details" class="clearfix">
          <div id="client"></div>
          <div id="invoice">
            <h1>Sales Invoices</h1>
            <div class="date">Date of Report: <%= @time.strftime("%d/%b/%Y") %></div>
            <div class="date">Time of Report: <%= @time.strftime("%I:%M %p") %></div>
            <div class="date">Total Invoices: <%= data.size %></div>
          </div>
        </div>

        <div>
          <table class="custom-table">
            <thead class="t_bg">
              <tr>
                <th class="text-center">Voucher</th>
                <th class="text-center">Company</th>
                <th class="text-center">Customer</th>
                <th class="text-center">Cell No</th>
                <th class="text-center">Reference</th>
                <th class="text-center">Total Bill</th>
                <th class="text-center">Discount</th>
                <th class="text-center">Paid</th>
                <th class="text-center">Remaining</th>
                <th class="text-center">Date</th>
              </tr>
            </thead>
            <tbody>
              <% grand_bill = grand_dis = grand_paid = 0.0 %>
              <% data.each do |it| %>
                <% bill = it['total_bill'].to_f %>
                <% dis  = it['discount_price'].to_f %>
                <% paid = it['amount'].to_f %>
                <% rem  = (bill - dis - paid).round(2) %>
                <% grand_bill += bill; grand_dis += dis; grand_paid += paid %>
                <% created_txt = ''
                   if it['created_at'].present?
                     dt = it['created_at']
                     t = dt.is_a?(String) ? Time.zone.parse(dt) : dt
                     created_txt = t.respond_to?(:strftime) ? t.strftime('%d-%b-%y %I:%M %p') : dt.to_s
                   end
                %>
                <tr>
                  <td class="text-center" width="60"><%= "#{it['voucher_id']}##{it['id']}" %></td>
                  <td class="text-center"><%= it.dig('sys_user', 'name').presence || it['sys_user_id'] %></td>
                  <td class="text-center"><%= it['l_c'] %></td>
                  <td class="text-center"><%= it['job_no'] %></td>
                  <td class="text-center"><%= it['reference_no'] %></td>
                  <td class="text-center"><%= number_with_delimiter(bill.round(2)) %></td>
                  <td class="text-center"><%= number_with_delimiter(dis.round(2)) %></td>
                  <td class="text-center"><%= number_with_delimiter(paid.round(2)) %></td>
                  <td class="text-center"><%= number_with_delimiter(rem) %></td>
                  <td class="text-center"><%= created_txt %></td>
                </tr>
              <% end %>
              <tr class="t_bg">
                <th class="text-center" colspan="5">Total</th>
                <th class="text-center"><%= number_with_delimiter(grand_bill.round(2)) %></th>
                <th class="text-center"><%= number_with_delimiter(grand_dis.round(2)) %></th>
                <th class="text-center"><%= number_with_delimiter(grand_paid.round(2)) %></th>
                <th class="text-center"><%= number_with_delimiter((grand_bill - grand_dis - grand_paid).round(2)) %></th>
                <th></th>
              </tr>
            </tbody>
          </table>
        </div>
      HTML
    },
    {
      title: "sales_invoices pdf for show",
      table_name: "sales_invoices",
      method_name: "show",
      extra_settings: { header: true, footer: true, page_size: "A4", orientation: "Portrait" }.to_json,
      content: <<~'HTML'
        <% @time = Time.zone.now %>
        <% it = data.is_a?(Array) ? data.first : data %>
        <div id="details" class="clearfix">
          <div id="client"></div>
          <div id="invoice">
            <h1>Sales Invoice <%= "#{it['voucher_id']}##{it['id']}" %></h1>
            <div class="date">Date of Report: <%= @time.strftime("%d/%b/%Y") %></div>
            <div class="date">Time of Report: <%= @time.strftime("%I:%M %p") %></div>
          </div>
        </div>

        <% bill = it['total_bill'].to_f %>
        <% dis  = it['discount_price'].to_f %>
        <% paid = it['amount'].to_f %>
        <div>
          <table class="custom-table">
            <tbody>
              <tr><th class="t_one">Voucher</th><td><%= "#{it['voucher_id']}##{it['id']}" %></td></tr>
              <tr><th class="t_one">Company</th><td><%= it.dig('sys_user', 'name').presence || it['sys_user_id'] %></td></tr>
              <tr><th class="t_one">Customer</th><td><%= it['l_c'] %></td></tr>
              <tr><th class="t_one">Cell No</th><td><%= it['job_no'] %></td></tr>
              <tr><th class="t_one">Reference</th><td><%= it['reference_no'] %></td></tr>
              <tr><th class="t_one">No. of Persons</th><td><%= it['company_name'] %></td></tr>
              <tr><th class="t_one">Total Bill</th><td><%= number_with_delimiter(bill.round(2)) %></td></tr>
              <tr><th class="t_one">Discount</th><td><%= number_with_delimiter(dis.round(2)) %></td></tr>
              <tr><th class="t_one">Paid</th><td><%= number_with_delimiter(paid.round(2)) %></td></tr>
              <tr><th class="t_one">Remaining</th><td><%= number_with_delimiter((bill - dis - paid).round(2)) %></td></tr>
              <tr><th class="t_one">Status</th><td><%= it['status'] %></td></tr>
              <tr><th class="t_one">Note</th><td><%= it['qr_code'] %></td></tr>
              <tr><th class="t_one">Created</th>
                <td>
                  <% if it['created_at'].present? %>
                    <% dt = it['created_at'] %>
                    <% t = dt.is_a?(String) ? Time.zone.parse(dt) : dt %>
                    <%= t.respond_to?(:strftime) ? t.strftime('%d-%b-%y %I:%M %p') : dt.to_s %>
                  <% end %>
                </td></tr>
            </tbody>
          </table>
        </div>
      HTML
    },
    {
      title: "sales_invoices pdf summary by kind",
      table_name: "sales_invoices",
      method_name: "index",
      extra_settings: { header: true, footer: true, page_size: "A4", orientation: "Portrait" }.to_json,
      content: <<~'HTML'
        <% @time = Time.zone.now %>
        <% kinds = Sale.kinds rescue {} %>
        <% by_kind = data.group_by { |r| r['kind'] } %>
        <div id="details" class="clearfix">
          <div id="client"></div>
          <div id="invoice">
            <h1>Sales Invoices - Summary by Kind</h1>
            <div class="date">Date of Report: <%= @time.strftime("%d/%b/%Y") %></div>
            <div class="date">Time of Report: <%= @time.strftime("%I:%M %p") %></div>
            <div class="date">Total Invoices: <%= data.size %></div>
          </div>
        </div>

        <div>
          <table class="custom-table">
            <thead class="t_bg">
              <tr>
                <th class="text-center">Kind</th>
                <th class="text-center">Count</th>
                <th class="text-center">Total Bill</th>
                <th class="text-center">Total Paid</th>
              </tr>
            </thead>
            <tbody>
              <% by_kind.each do |kind, rows| %>
                <% kind_label = kinds.respond_to?(:key) ? (kinds.key(kind) || kind) : kind %>
                <tr>
                  <td class="text-center"><%= kind_label.to_s.titleize %></td>
                  <td class="text-center"><%= rows.size %></td>
                  <td class="text-center"><%= number_with_delimiter(rows.sum { |r| r['total_bill'].to_f }.round(2)) %></td>
                  <td class="text-center"><%= number_with_delimiter(rows.sum { |r| r['amount'].to_f }.round(2)) %></td>
                </tr>
              <% end %>
            </tbody>
          </table>
        </div>
      HTML
    },

    # ---------------- Purchases (voucher headers, supplier side) ----------------
    {
      title: "purchases pdf for index",
      table_name: "purchases",
      method_name: "index",
      extra_settings: { header: true, footer: true, page_size: "A4", orientation: "Landscape" }.to_json,
      content: <<~'HTML'
        <% @time = Time.zone.now %>
        <div id="details" class="clearfix">
          <div id="client"></div>
          <div id="invoice">
            <h1>Purchases</h1>
            <div class="date">Date of Report: <%= @time.strftime("%d/%b/%Y") %></div>
            <div class="date">Time of Report: <%= @time.strftime("%I:%M %p") %></div>
            <div class="date">Total Purchases: <%= data.size %></div>
          </div>
        </div>

        <div>
          <table class="custom-table">
            <thead class="t_bg">
              <tr>
                <th class="text-center">Voucher</th>
                <th class="text-center">Supplier</th>
                <th class="text-center">Supplier Name</th>
                <th class="text-center">Bill / PO No</th>
                <th class="text-center">Reference</th>
                <th class="text-center">Total Bill</th>
                <th class="text-center">Discount</th>
                <th class="text-center">Paid</th>
                <th class="text-center">Remaining</th>
                <th class="text-center">Date</th>
              </tr>
            </thead>
            <tbody>
              <% grand_bill = grand_dis = grand_paid = 0.0 %>
              <% data.each do |it| %>
                <% bill = it['total_bill'].to_f %>
                <% dis  = it['discount_price'].to_f %>
                <% paid = it['amount'].to_f %>
                <% rem  = (bill - dis - paid).round(2) %>
                <% grand_bill += bill; grand_dis += dis; grand_paid += paid %>
                <% created_txt = ''
                   if it['created_at'].present?
                     dt = it['created_at']
                     t = dt.is_a?(String) ? Time.zone.parse(dt) : dt
                     created_txt = t.respond_to?(:strftime) ? t.strftime('%d-%b-%y %I:%M %p') : dt.to_s
                   end
                %>
                <tr>
                  <td class="text-center" width="60"><%= "#{it['voucher_id']}##{it['id']}" %></td>
                  <td class="text-center"><%= it.dig('sys_user', 'name').presence || it['sys_user_id'] %></td>
                  <td class="text-center"><%= it['l_c'] %></td>
                  <td class="text-center"><%= it['bill_no'] %></td>
                  <td class="text-center"><%= it['reference_no'] %></td>
                  <td class="text-center"><%= number_with_delimiter(bill.round(2)) %></td>
                  <td class="text-center"><%= number_with_delimiter(dis.round(2)) %></td>
                  <td class="text-center"><%= number_with_delimiter(paid.round(2)) %></td>
                  <td class="text-center"><%= number_with_delimiter(rem) %></td>
                  <td class="text-center"><%= created_txt %></td>
                </tr>
              <% end %>
              <tr class="t_bg">
                <th class="text-center" colspan="5">Total</th>
                <th class="text-center"><%= number_with_delimiter(grand_bill.round(2)) %></th>
                <th class="text-center"><%= number_with_delimiter(grand_dis.round(2)) %></th>
                <th class="text-center"><%= number_with_delimiter(grand_paid.round(2)) %></th>
                <th class="text-center"><%= number_with_delimiter((grand_bill - grand_dis - grand_paid).round(2)) %></th>
                <th></th>
              </tr>
            </tbody>
          </table>
        </div>
      HTML
    },
    {
      title: "purchases pdf for show",
      table_name: "purchases",
      method_name: "show",
      extra_settings: { header: true, footer: true, page_size: "A4", orientation: "Portrait" }.to_json,
      content: <<~'HTML'
        <% @time = Time.zone.now %>
        <% it = data.is_a?(Array) ? data.first : data %>
        <div id="details" class="clearfix">
          <div id="client"></div>
          <div id="invoice">
            <h1>Purchase <%= "#{it['voucher_id']}##{it['id']}" %></h1>
            <div class="date">Date of Report: <%= @time.strftime("%d/%b/%Y") %></div>
            <div class="date">Time of Report: <%= @time.strftime("%I:%M %p") %></div>
          </div>
        </div>

        <% bill = it['total_bill'].to_f %>
        <% dis  = it['discount_price'].to_f %>
        <% paid = it['amount'].to_f %>
        <div>
          <table class="custom-table">
            <tbody>
              <tr><th class="t_one">Voucher</th><td><%= "#{it['voucher_id']}##{it['id']}" %></td></tr>
              <tr><th class="t_one">Supplier</th><td><%= it.dig('sys_user', 'name').presence || it['sys_user_id'] %></td></tr>
              <tr><th class="t_one">Supplier Name</th><td><%= it['l_c'] %></td></tr>
              <tr><th class="t_one">Bill / PO No</th><td><%= it['bill_no'] %></td></tr>
              <tr><th class="t_one">Reference</th><td><%= it['reference_no'] %></td></tr>
              <tr><th class="t_one">Total Bill</th><td><%= number_with_delimiter(bill.round(2)) %></td></tr>
              <tr><th class="t_one">Discount</th><td><%= number_with_delimiter(dis.round(2)) %></td></tr>
              <tr><th class="t_one">Paid</th><td><%= number_with_delimiter(paid.round(2)) %></td></tr>
              <tr><th class="t_one">Remaining</th><td><%= number_with_delimiter((bill - dis - paid).round(2)) %></td></tr>
              <tr><th class="t_one">Status</th><td><%= it['status'] %></td></tr>
              <tr><th class="t_one">Created</th>
                <td>
                  <% if it['created_at'].present? %>
                    <% dt = it['created_at'] %>
                    <% t = dt.is_a?(String) ? Time.zone.parse(dt) : dt %>
                    <%= t.respond_to?(:strftime) ? t.strftime('%d-%b-%y %I:%M %p') : dt.to_s %>
                  <% end %>
                </td></tr>
            </tbody>
          </table>
        </div>
      HTML
    },
    {
      title: "purchases pdf summary by kind",
      table_name: "purchases",
      method_name: "index",
      extra_settings: { header: true, footer: true, page_size: "A4", orientation: "Portrait" }.to_json,
      content: <<~'HTML'
        <% @time = Time.zone.now %>
        <% kinds = Purchase.kinds rescue {} %>
        <% by_kind = data.group_by { |r| r['kind'] } %>
        <div id="details" class="clearfix">
          <div id="client"></div>
          <div id="invoice">
            <h1>Purchases - Summary by Kind</h1>
            <div class="date">Date of Report: <%= @time.strftime("%d/%b/%Y") %></div>
            <div class="date">Time of Report: <%= @time.strftime("%I:%M %p") %></div>
            <div class="date">Total Purchases: <%= data.size %></div>
          </div>
        </div>

        <div>
          <table class="custom-table">
            <thead class="t_bg">
              <tr>
                <th class="text-center">Kind</th>
                <th class="text-center">Count</th>
                <th class="text-center">Total Bill</th>
                <th class="text-center">Total Paid</th>
              </tr>
            </thead>
            <tbody>
              <% by_kind.each do |kind, rows| %>
                <% kind_label = kinds.respond_to?(:key) ? (kinds.key(kind) || kind) : kind %>
                <tr>
                  <td class="text-center"><%= kind_label.to_s.titleize %></td>
                  <td class="text-center"><%= rows.size %></td>
                  <td class="text-center"><%= number_with_delimiter(rows.sum { |r| r['total_bill'].to_f }.round(2)) %></td>
                  <td class="text-center"><%= number_with_delimiter(rows.sum { |r| r['amount'].to_f }.round(2)) %></td>
                </tr>
              <% end %>
            </tbody>
          </table>
        </div>
      HTML
    },
  ]

  pdf_templates.each do |attrs|
    record = PdfTemplate.find_or_initialize_by(
      title: attrs[:title],
      table_name: attrs[:table_name],
      method_name: attrs[:method_name]
    )
  
    action = record.new_record? ? 'Created' : 'Updated'
  
    record.extra_settings = attrs[:extra_settings]
    record.content = attrs[:content]
    record.save!
  
    puts "#{action} PDF template: #{record.title}"
  end
  


  # #---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------
  # #---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------
  # #---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------
  # #CSVs
  # #---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------
  # #---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------
  # #---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------



  csv_templates = [
    # Cities
    { title: "Csv Template for Cities index", table_name: "cities", method_name: "index", header: "{id:'Reg #', code:'Code', title:'Title', comment: 'Comment'}" },
    { title: "Csv Template for Cities show", table_name: "cities", method_name: "show", header: "{id:'Reg #', code:'Code', title:'Title', comment: 'Comment'}" },

    # Departments
    { title: "Csv Template for Departments index", table_name: "departments", method_name: "index", header: "{id:'Reg #', code:'Code', title:'Title', comment: 'Comment'}" },
    { title: "Csv Template for Departments show", table_name: "departments", method_name: "show", header: "{id:'Reg #', code:'Code', title:'Title', comment: 'Comment'}" },

    # Product Categories
    { title: "Csv Template for Product Categories index", table_name: "product_categories", method_name: "index", header: "{id:'Reg #', code:'Code', title:'Title', comment: 'Comment'}" },
    { title: "Csv Template for Product Categories show", table_name: "product_categories", method_name: "show", header: "{id:'Reg #', code:'Code', title:'Title', comment: 'Comment'}" },

    # Product Sub Categories
    { title: "Csv Template for Product Sub Categories index", table_name: "product_sub_categories", method_name: "index", header: "{id:'Reg #', code:'Code', title:'Title', comment: 'Comment'}" },
    { title: "Csv Template for Product Sub Categories show", table_name: "product_sub_categories", method_name: "show", header: "{id:'Reg #', code:'Code', title:'Title', comment: 'Comment'}" },

    # Pdf Templates
    { title: "Csv Template for PdfTemplates index", table_name: "pdf_templates", method_name: "index",
      instruction: "This template is used to export pdf templates list in CSV format.",
      extra_settings: { include_headers: true, encoding: "UTF-8" }.to_json,
      default_content: "ID, Code, Title, Comment, Bank Name, Balance",
      header: "{id:'Reg #', code:'Code', title:'Title', comment:'Comment', method_name:'Method', table_name:'Table', instruction:'Instruction', extra_settings:'Extra Settings', default_content:'Default Content'}"
    },
    { title: "Csv Template for PdfTemplates show", table_name: "pdf_templates", method_name: "show",
      instruction: "This template is used to export a single pdf templates details in CSV format.",
      extra_settings: { include_headers: true, encoding: "UTF-8" }.to_json,
      default_content: "ID, Code, Title, Comment, Bank Name, Balance",
      header: "{id:'Reg #', code:'Code', title:'Title', comment:'Comment', method_name:'Method', table_name:'Table', instruction:'Instruction', extra_settings:'Extra Settings', default_content:'Default Content'}"
    },

    # CSV Templates
    { title: "Csv Template for CsvTemplates index", table_name: "csv_templates", method_name: "index",
      instruction: "This template is used to export csv templates list in CSV format.",
      extra_settings: { include_headers: true, encoding: "UTF-8" }.to_json,
      default_content: "ID, Code, Title, Comment, Bank Name, Balance",
      header: "{id:'Reg #', code:'Code', title:'Title', comment:'Comment', method_name:'Method', table_name:'Table', instruction:'Instruction', extra_settings:'Extra Settings', default_content:'Default Content'}"
    },
    { title: "Csv Template for CsvTemplates show", table_name: "csv_templates", method_name: "show",
      instruction: "This template is used to export a single csv template details in CSV format.",
      extra_settings: { include_headers: true, encoding: "UTF-8" }.to_json,
      default_content: "ID, Code, Title, Comment, Bank Name, Balance",
      header: "{id:'Reg #', code:'Code', title:'Title', comment:'Comment', method_name:'Method', table_name:'Table', instruction:'Instruction', extra_settings:'Extra Settings', default_content:'Default Content'}"
    },

    # Reports
    { title: "Csv Template for Reports index", table_name: "reports", method_name: "index",
      instruction: "This template is used to export reports list in CSV format.",
      extra_settings: { include_headers: true, encoding: "UTF-8" }.to_json,
      default_content: "ID, Code, Title, Description, Link, Report Model, Extra JSON",
      header: "{id:'Reg #', code:'Code', title:'Title', description:'Description', link:'Link', report_model:'Report Model', extra_json:'Extra JSON'}"
    },
    { title: "Csv Template for Reports show", table_name: "reports", method_name: "show",
      instruction: "This template is used to export a single report details in CSV format.",
      extra_settings: { include_headers: true, encoding: "UTF-8" }.to_json,
      default_content: "ID, Code, Title, Description, Link, Report Model, Extra JSON",
      header: "{id:'Reg #', code:'Code', title:'Title', description:'Description', link:'Link', report_model:'Report Model', extra_json:'Extra JSON'}"
    },

    # PdfTemplateElements
    { title: "Csv Template for PdfTemplateElements index", table_name: "pdf_template_elements", method_name: "index",
      instruction: "This template is used to export PdfTemplateElements list in CSV format.",
      extra_settings: { include_headers: true, encoding: "UTF-8" }.to_json,
      default_content: "ID, Code, Title, PDF Template, Comment, Content",
      header: "{id:'ID', code:'Code', title:'Title', pdf_template_id:'PDF Template', comment:'Comment', content:'Content'}"
    },
    { title: "Csv Template for PdfTemplateElements show", table_name: "pdf_template_elements", method_name: "show",
      instruction: "This template is used to export a single PdfTemplateElement details in CSV format.",
      extra_settings: { include_headers: true, encoding: "UTF-8" }.to_json,
      default_content: "ID, Code, Title, PDF Template, Comment, Content",
      header: "{id:'ID', code:'Code', title:'Title', pdf_template_id:'PDF Template', comment:'Comment', content:'Content'}"
    },

    # Accounts
    { title: "Csv Template for Accounts index", table_name: "accounts", method_name: "index",
      instruction: "This template is used to export Accounts list in CSV format.",
      extra_settings: { include_headers: true, encoding: "UTF-8" }.to_json,
      default_content: "ID, Code, Title, Bank Name, IBAN Number, Amount, Comment, User, Default Account",
      header: "{id:'ID', code:'Code', title:'Title', bank_name:'Bank Name', iban_number:'IBAN Number', amount:'Amount', comment:'Comment', user_id:'User', default_account:'Default Account', chart_of_account_id:'Chart of Account'}"
    },
    { title: "Csv Template for Accounts show", table_name: "accounts", method_name: "show",
      instruction: "This template is used to export a single Account details in CSV format.",
      extra_settings: { include_headers: true, encoding: "UTF-8" }.to_json,
      default_content: "ID, Code, Title, Bank Name, IBAN Number, Amount, Comment, User, Default Account",
      header: "{id:'ID', code:'Code', title:'Title', bank_name:'Bank Name', iban_number:'IBAN Number', amount:'Amount', comment:'Comment', user_id:'User', default_account:'Default Account', chart_of_account_id:'Chart of Account'}"
    },

    # Users
    { title: "Csv Template for Users index", table_name: "users", method_name: "index",
      instruction: "This template is used to export Users list in CSV format.",
      extra_settings: { include_headers: true, encoding: "UTF-8" }.to_json,
      default_content: "ID, Name, User Name, Email, Roles, City, Phone, Address, Fax, Creator",
      header: "{id:'ID', name:'Name', user_name:'User Name', email:'Email', roles_mask:'Roles', city:'City', phone:'Phone', address:'Address', fax:'Fax', created_by_id:'Creator'}"
    },
    { title: "Csv Template for Users show", table_name: "users", method_name: "show",
      instruction: "This template is used to export a single User details in CSV format.",
      extra_settings: { include_headers: true, encoding: "UTF-8" }.to_json,
      default_content: "ID, Name, User Name, Email, Roles, City, Phone, Address, Fax, Creator",
      header: "{id:'ID', name:'Name', user_name:'User Name', email:'Email', roles_mask:'Roles', city:'City', phone:'Phone', address:'Address', fax:'Fax', created_by_id:'Creator'}"
    },

    # Account Types
    { title: "Csv Template for AccountTypes index", table_name: "account_types", method_name: "index", header: "{id:'Reg #', code:'Code', title:'Title', comment: 'Comment'}" },
    { title: "Csv Template for AccountTypes show", table_name: "account_types", method_name: "show", header: "{id:'Reg #', code:'Code', title:'Title', comment: 'Comment'}" },

    # SysUsers
    { title: "Csv Template for SysUsers index", table_name: "sys_users", method_name: "index",
      instruction: "This template is used to export SysUsers list in CSV format.",
      extra_settings: { include_headers: true, encoding: "UTF-8" }.to_json,
      default_content: "ID, Code, Name, User Group, Status, Occupation, Opening Balance, Balance, Jama/Benam, Mobile, Address",
      header: "{id:'ID', code:'Code', name:'Name', user_group:'User Group', status:'Status', occupation:'Occupation', opening_balance:'Opening Balance', balance:'Balance', jama_benam:'Jama/Benam', mobile:'Mobile', address:'Address'}"
    },
    { title: "Csv Template for SysUsers show", table_name: "sys_users", method_name: "show",
      instruction: "This template is used to export a single SysUser details in CSV format.",
      extra_settings: { include_headers: true, encoding: "UTF-8" }.to_json,
      default_content: "ID, Code, Name, User Group, Status, Occupation, Opening Balance, Balance, Jama/Benam, Mobile, Address",
      header: "{id:'ID', code:'Code', name:'Name', user_group:'User Group', status:'Status', occupation:'Occupation', opening_balance:'Opening Balance', balance:'Balance', jama_benam:'Jama/Benam', mobile:'Mobile', address:'Address'}"
    },
    { title: "Csv Template for SysUsers payables", table_name: "sys_users", method_name: "payable",
      instruction: "This template is used to export a payable SysUser details in CSV format.",
      extra_settings: { include_headers: true, encoding: "UTF-8" }.to_json,
      default_content: "ID, Code, Name, User Group, Status, Occupation, Opening Balance, Balance, Jama/Benam, Mobile, Address",
      header: "{id:'ID', code:'Code', name:'Name', user_group:'User Group', status:'Status', occupation:'Occupation', opening_balance:'Opening Balance', balance:'Balance', jama_benam:'Jama/Benam', mobile:'Mobile', address:'Address'}"
    },
    { title: "Csv Template for SysUsers receiveable", table_name: "sys_users", method_name: "receiveable",
      instruction: "This template is used to export a receiveable SysUser details in CSV format.",
      extra_settings: { include_headers: true, encoding: "UTF-8" }.to_json,
      default_content: "ID, Code, Name, User Group, Status, Occupation, Opening Balance, Balance, Jama/Benam, Mobile, Address",
      header: "{id:'ID', code:'Code', name:'Name', user_group:'User Group', status:'Status', occupation:'Occupation', opening_balance:'Opening Balance', balance:'Balance', jama_benam:'Jama/Benam', mobile:'Mobile', address:'Address'}"
    },

    # User Types
    { title: "Csv Template for UserTypes index", table_name: "user_types", method_name: "index", header: "{id:'Reg #', code:'Code', title:'Title', discount_by_percentage:'Discount %', discount_by_amount:'Discount Amount', comment: 'Comment'}" },
    { title: "Csv Template for UserTypes show", table_name: "user_types", method_name: "show", header: "{id:'Reg #', code:'Code', title:'Title', discount_by_percentage:'Discount %', discount_by_amount:'Discount Amount', comment: 'Comment'}" },

    # User Groups
    { title: "Csv Template for UserGroups index", table_name: "user_groups", method_name: "index", header: "{id:'Reg #', title:'Title', comment: 'Comment'}" },
    { title: "Csv Template for UserGroups show", table_name: "user_groups", method_name: "show", header: "{id:'Reg #', title:'Title', comment: 'Comment'}" },

    # Deal Types
    { title: "Csv Template for DealTypes index", table_name: "deal_types", method_name: "index", header: "{id:'Reg #', code:'Code', title:'Title', comment: 'Comment'}" },
    { title: "Csv Template for DealTypes show", table_name: "deal_types", method_name: "show", header: "{id:'Reg #', code:'Code', title:'Title', comment: 'Comment'}" },

    # Task Types
    { title: "Csv Template for TaskTypes index", table_name: "task_types", method_name: "index", header: "{id:'Reg #', code:'Code', title:'Title', comment: 'Comment'}" },
    { title: "Csv Template for TaskTypes show", table_name: "task_types", method_name: "show", header: "{id:'Reg #', code:'Code', title:'Title', comment: 'Comment'}" },

    # Follow Ups
    { title: "Csv Template for FollowUps index", table_name: "follow_ups", method_name: "index", header: "{id:'Reg #', followable_type:'Followable Type', followable_id:'Followable ID', task_type_id:'Task Type', priority:'Priority', assigned_to_id:'Assigned To', date:'Date', comment:'Comment'}" },
    { title: "Csv Template for FollowUps show", table_name: "follow_ups", method_name: "show", header: "{id:'Reg #', followable_type:'Followable Type', followable_id:'Followable ID', task_type_id:'Task Type', priority:'Priority', assigned_to_id:'Assigned To', date:'Date', comment:'Comment'}" },

    # Lead Projects
    { title: "Csv Template for LeadProjects index", table_name: "lead_projects", method_name: "index", header: "{id:'Reg #', code:'Code', title:'Title', comment: 'Comment'}" },
    { title: "Csv Template for LeadProjects show", table_name: "lead_projects", method_name: "show", header: "{id:'Reg #', code:'Code', title:'Title', comment: 'Comment'}" },

    # Lead Statuses
    { title: "Csv Template for LeadStatuses index", table_name: "lead_statuses", method_name: "index", header: "{id:'Reg #', code:'Code', title:'Title', comment: 'Comment'}" },
    { title: "Csv Template for LeadStatuses show", table_name: "lead_statuses", method_name: "show", header: "{id:'Reg #', code:'Code', title:'Title', comment: 'Comment'}" },

    # Lead Sources
    { title: "Csv Template for LeadSources index", table_name: "lead_sources", method_name: "index", header: "{id:'Reg #', code:'Code', title:'Title', comment: 'Comment'}" },
    { title: "Csv Template for LeadSources show", table_name: "lead_sources", method_name: "show", header: "{id:'Reg #', code:'Code', title:'Title', comment: 'Comment'}" },

    # Client Statuses
    { title: "Csv Template for ClientStatuses index", table_name: "client_statuses", method_name: "index", header: "{id:'Reg #', code:'Code', title:'Title', comment: 'Comment'}" },
    { title: "Csv Template for ClientStatuses show", table_name: "client_statuses", method_name: "show", header: "{id:'Reg #', code:'Code', title:'Title', comment: 'Comment'}" },

    # Leads
    { title: "Csv Template for Leads index", table_name: "leads", method_name: "index", header: "{id:'Reg #', code:'Code', name:'Name', cnic:'CNIC', deal_type_id:'Deal Type', lead_project_id:'Lead Project', lead_status_id:'Lead Status', client_status_id:'Client Status', lead_source_id:'Lead Source', occupation:'Occupation', status:'Status'}" },
    { title: "Csv Template for Leads show", table_name: "leads", method_name: "show", header: "{id:'Reg #', code:'Code', name:'Name', cnic:'CNIC', deal_type_id:'Deal Type', lead_project_id:'Lead Project', lead_status_id:'Lead Status', client_status_id:'Client Status', lead_source_id:'Lead Source', occupation:'Occupation', status:'Status'}" },

    # Item Types
    { title: "Csv Template for ItemTypes index", table_name: "item_types", method_name: "index", header: "{id:'Reg #', code:'Code', title:'Title', comment: 'Comment'}" },
    { title: "Csv Template for ItemTypes show", table_name: "item_types", method_name: "show", header: "{id:'Reg #', code:'Code', title:'Title', comment: 'Comment'}" },

    # Products
    { title: "Csv Template for Products index", table_name: "products", method_name: "index", header: "{id:'Reg #', code:'Code', title:'Title', comment: 'Comment'}" },
    { title: "Csv Template for Products show", table_name: "products", method_name: "show", header: "{id:'Reg #', code:'Code', title:'Title', comment: 'Comment'}" },

    # Items
    { title: "Csv Template for Items index", table_name: "items", method_name: "index", header: "{id:'Reg #', code:'Code', title:'Title', comment: 'Comment'}" },
    { title: "Csv Template for Items show", table_name: "items", method_name: "show", header: "{id:'Reg #', code:'Code', title:'Title', comment: 'Comment'}" },

    # Countries
    { title: "Csv Template for Countries index", table_name: "countries", method_name: "index", header: "{id:'Reg #', code:'Code', title:'Title', comment: 'Comment'}" },
    { title: "Csv Template for Countries show", table_name: "countries", method_name: "show", header: "{id:'Reg #', code:'Code', title:'Title', comment: 'Comment'}" },

    # Product Stocks
    { title: "Csv Template for ProductStocks index", table_name: "product_stocks", method_name: "index", header: "{id:'Reg #', code:'Code', title:'Title', comment: 'Comment'}" },
    { title: "Csv Template for ProductStocks show", table_name: "product_stocks", method_name: "show", header: "{id:'Reg #', code:'Code', title:'Title', comment: 'Comment'}" },

    # Staff
    { title: "Csv Template for Staffs index", table_name: "staffs", method_name: "index", header: "{id:'Reg #', code:'Code', name:'Title', status: 'Status'}" },
    { title: "Csv Template for Staffs show", table_name: "staffs", method_name: "show", header: "{id:'Reg #', code:'Code', name:'Title', status: 'Status'}" },

    # Staff
    { title: "Csv Template for Payments index", table_name: "payments", method_name: "index", header: "{id:'Reg #', code:'Code', credit:'Credit', debit: 'Debit', amount: 'Balance', transaction_at: 'Transaction Date', created_at: 'Posted Date'}" },
    { title: "Csv Template for Payments show", table_name: "payments", method_name: "show", header: "{id:'Reg #', code:'Code', credit:'Credit', debit: 'Debit', amount: 'Balance', transaction_at: 'Transaction Date', created_at: 'Posted Date'}" },

    # Expense Types
    { title: "Csv Template for Expense Types index", table_name: "expense_types", method_name: "index", header: "{id:'Reg #', code:'Code', title:'Title', comment: 'Comment'}" },
    { title: "Csv Template for Expense Types show", table_name: "expense_types", method_name: "show", header: "{id:'Reg #', code:'Code', title:'Title', comment: 'Comment'}" },

    # Expense Vouchers
    { title: "Csv Template for Expense Vouchers index", table_name: "expense_vouchers", method_name: "index", header: "{id:'Reg #', code:'Code', voucher_date:'Voucher Date', credit:'Credit', debit:'Debit', expense_type_id:'Expense Type', comment:'Comment', created_at:'Created At'}" },
    { title: "Csv Template for Expense Vouchers show", table_name: "expense_vouchers", method_name: "show", header: "{id:'Reg #', code:'Code', voucher_date:'Voucher Date', credit:'Credit', debit:'Debit', expense_type_id:'Expense Type', comment:'Comment', created_at:'Created At'}" },

    # Expenses
    { title: "Csv Template for Expenses index", table_name: "expenses", method_name: "index", header: "{id:'Reg #', date:'Date', type_wise:'Type Wise', debit:'Debit', credit:'Credit', paid_by:'Paid By', expense_remark:'Expense Remark', comment:'Comment'}" },
    { title: "Csv Template for Expenses show", table_name: "expenses", method_name: "show", header: "{id:'Reg #', code:'Code', expense:'Expense', credit:'Credit', debit:'Debit', expense_type_id:'Expense Type', account_id:'Account', comment:'Comment', created_at:'Created At'}" },

    # Call Logs
    { title: "Csv Template for CallLogs index", table_name: "call_logs", method_name: "index",
      instruction: "Export the list of call logs in CSV format.",
      extra_settings: { include_headers: true, encoding: "UTF-8" }.to_json,
      default_content: "ID, Caller, Phone, Type, Duration, Called At, Logged By, Contact, Notes",
      header: "{id:'Reg #', caller_name:'Caller', phone_number:'Phone', call_type:'Type', duration:'Duration (s)', called_at:'Called At', 'user.name'=>'Logged By', 'sys_user.name'=>'Contact', notes:'Notes', created_at:'Created At'}" },
    { title: "Csv Template for CallLogs show", table_name: "call_logs", method_name: "show",
      instruction: "Export a single call log's details in CSV format.",
      extra_settings: { include_headers: true, encoding: "UTF-8" }.to_json,
      default_content: "ID, Caller, Phone, Type, Duration, Called At, Logged By, Contact, Notes",
      header: "{id:'Reg #', caller_name:'Caller', phone_number:'Phone', call_type:'Type', duration:'Duration (s)', called_at:'Called At', 'user.name'=>'Logged By', 'sys_user.name'=>'Contact', notes:'Notes', created_at:'Created At'}" },
    { title: "Csv Template for CallLogs incoming", table_name: "call_logs", method_name: "index",
      instruction: "Export incoming calls only.",
      extra_settings: { include_headers: true, encoding: "UTF-8", filter: { call_type: "incoming" } }.to_json,
      default_content: "ID, Caller, Phone, Duration, Called At, Logged By, Contact, Notes",
      header: "{id:'Reg #', caller_name:'Caller', phone_number:'Phone', duration:'Duration (s)', called_at:'Called At', 'user.name'=>'Logged By', 'sys_user.name'=>'Contact', notes:'Notes'}" },
    { title: "Csv Template for CallLogs outgoing", table_name: "call_logs", method_name: "index",
      instruction: "Export outgoing calls only.",
      extra_settings: { include_headers: true, encoding: "UTF-8", filter: { call_type: "outgoing" } }.to_json,
      default_content: "ID, Caller, Phone, Duration, Called At, Logged By, Contact, Notes",
      header: "{id:'Reg #', caller_name:'Caller', phone_number:'Phone', duration:'Duration (s)', called_at:'Called At', 'user.name'=>'Logged By', 'sys_user.name'=>'Contact', notes:'Notes'}" },
    { title: "Csv Template for CallLogs missed", table_name: "call_logs", method_name: "index",
      instruction: "Export missed calls for follow-up.",
      extra_settings: { include_headers: true, encoding: "UTF-8", filter: { call_type: "missed" } }.to_json,
      default_content: "ID, Caller, Phone, Called At, Logged By, Contact, Notes",
      header: "{id:'Reg #', caller_name:'Caller', phone_number:'Phone', called_at:'Called At', 'user.name'=>'Logged By', 'sys_user.name'=>'Contact', notes:'Notes'}" },
    { title: "Csv Template for CallLogs summary", table_name: "call_logs", method_name: "index",
      instruction: "Compact summary export - phone, type and duration only.",
      extra_settings: { include_headers: true, encoding: "UTF-8" }.to_json,
      default_content: "Phone, Type, Duration, Called At",
      header: "{phone_number:'Phone', call_type:'Type', duration:'Duration (s)', called_at:'Called At'}" },

    { title: "Csv Template for Inward without Racking", table_name: "order_inwards", method_name: "index",
      instruction: "Gate entries with party, account, declared quantity and received amount.",
      extra_settings: { include_headers: true, encoding: "UTF-8" }.to_json,
      default_content: "Voucher, Party, Account, Lots, Quantity, Received, Date",
      header: "{id:'Voucher', 'sys_user.name'=>'Party', 'account.title'=>'Account', 'order_inward_items.size'=>'Lots', items_quantity:'Quantity', amount:'Received', created_at:'Date'}" },

    { title: "Csv Template for Outward without Racking", table_name: "order_outwards", method_name: "index",
      instruction: "Gate passes with party, account, released quantity and received amount.",
      extra_settings: { include_headers: true, encoding: "UTF-8" }.to_json,
      default_content: "Voucher, Party, Account, Lots, Quantity, Received, Date",
      header: "{id:'Voucher', 'sys_user.name'=>'Party', 'account.title'=>'Account', 'order_outward_items.size'=>'Lots', items_quantity:'Quantity', amount:'Received', created_at:'Date'}" },

    { title: "Csv Template for Inward with Racking", table_name: "cold_storage_inwards", method_name: "index",
      instruction: "Storage receipts with party, stock booked in, stock still held and loading charges.",
      extra_settings: { include_headers: true, encoding: "UTF-8" }.to_json,
      default_content: "Voucher, Party, Account, Gate Entry, Lots, Stock In, Carriage, Loading, Received, Date",
      header: "{id:'Voucher', 'sys_user.name'=>'Party', 'account.title'=>'Account', order_inward_id:'Gate Entry', 'cold_storage_inward_items.size'=>'Lots', items_stock:'Stock In', carriage:'Carriage', loading:'Loading', amount:'Received', created_at:'Date'}" },

    { title: "Csv Template for Outward with Racking", table_name: "cold_storage_outwards", method_name: "index",
      instruction: "Storage issues with party, stock released and the storage rent billed.",
      extra_settings: { include_headers: true, encoding: "UTF-8" }.to_json,
      default_content: "Voucher, Party, Account, Gate Pass, Lots, Stock Out, Rent Billed, Received, Date",
      header: "{id:'Voucher', 'sys_user.name'=>'Party', 'account.title'=>'Account', order_outward_id:'Gate Pass', 'cold_storage_outward_items.size'=>'Lots', items_stock:'Stock Out', rent_total:'Rent Billed', amount:'Received', created_at:'Date'}" },

    # Sales Invoices (Taxi / voucher headers)
    { title: "Csv Template for SalesInvoices index", table_name: "sales_invoices", method_name: "index",
      instruction: "Export the list of sales invoices in CSV format.",
      extra_settings: { include_headers: true, encoding: "UTF-8" }.to_json,
      default_content: "ID, Voucher, Company, Customer, Cell No, Reference, Total Bill, Discount, Paid, Date",
      header: "{id:'Reg #', voucher_id:'Voucher', 'sys_user.name'=>'Company', l_c:'Customer', job_no:'Cell No', reference_no:'Reference', kind:'Kind', total_bill:'Total Bill', discount_price:'Discount', amount:'Paid', status:'Status', created_at:'Created At'}" },
    { title: "Csv Template for SalesInvoices show", table_name: "sales_invoices", method_name: "show",
      instruction: "Export a single sales invoice's details in CSV format.",
      extra_settings: { include_headers: true, encoding: "UTF-8" }.to_json,
      default_content: "ID, Voucher, Company, Customer, Cell No, Reference, Total Bill, Discount, Paid, Date",
      header: "{id:'Reg #', voucher_id:'Voucher', 'sys_user.name'=>'Company', l_c:'Customer', job_no:'Cell No', reference_no:'Reference', company_name:'No. of Persons', kind:'Kind', total_bill:'Total Bill', discount_price:'Discount', amount:'Paid', status:'Status', qr_code:'Note', created_at:'Created At'}" },
    { title: "Csv Template for SalesInvoices pending", table_name: "sales_invoices", method_name: "index",
      instruction: "Export invoices with an outstanding balance (paid less than total).",
      extra_settings: { include_headers: true, encoding: "UTF-8", filter: { remaining_gt: 0 } }.to_json,
      default_content: "ID, Voucher, Company, Customer, Cell No, Total Bill, Paid, Date",
      header: "{id:'Reg #', voucher_id:'Voucher', 'sys_user.name'=>'Company', l_c:'Customer', job_no:'Cell No', total_bill:'Total Bill', amount:'Paid', created_at:'Created At'}" },
    { title: "Csv Template for SalesInvoices summary", table_name: "sales_invoices", method_name: "index",
      instruction: "Compact summary export - voucher, company, total and paid only.",
      extra_settings: { include_headers: true, encoding: "UTF-8" }.to_json,
      default_content: "Voucher, Company, Total Bill, Paid",
      header: "{voucher_id:'Voucher', 'sys_user.name'=>'Company', total_bill:'Total Bill', amount:'Paid'}" },

    # Purchases (voucher headers, supplier side)
    { title: "Csv Template for Purchases index", table_name: "purchases", method_name: "index",
      instruction: "Export the list of purchases in CSV format.",
      extra_settings: { include_headers: true, encoding: "UTF-8" }.to_json,
      default_content: "ID, Voucher, Supplier, Supplier Name, Bill/PO No, Reference, Total Bill, Discount, Paid, Date",
      header: "{id:'Reg #', voucher_id:'Voucher', 'sys_user.name'=>'Supplier', l_c:'Supplier Name', bill_no:'Bill/PO No', reference_no:'Reference', kind:'Kind', total_bill:'Total Bill', discount_price:'Discount', amount:'Paid', status:'Status', created_at:'Created At'}" },
    { title: "Csv Template for Purchases show", table_name: "purchases", method_name: "show",
      instruction: "Export a single purchase's details in CSV format.",
      extra_settings: { include_headers: true, encoding: "UTF-8" }.to_json,
      default_content: "ID, Voucher, Supplier, Supplier Name, Bill/PO No, Reference, Total Bill, Discount, Paid, Date",
      header: "{id:'Reg #', voucher_id:'Voucher', 'sys_user.name'=>'Supplier', l_c:'Supplier Name', bill_no:'Bill/PO No', reference_no:'Reference', kind:'Kind', total_bill:'Total Bill', discount_price:'Discount', amount:'Paid', status:'Status', created_at:'Created At'}" },
    { title: "Csv Template for Purchases pending", table_name: "purchases", method_name: "index",
      instruction: "Export purchases with an outstanding balance (paid less than total).",
      extra_settings: { include_headers: true, encoding: "UTF-8", filter: { remaining_gt: 0 } }.to_json,
      default_content: "ID, Voucher, Supplier, Supplier Name, Bill/PO No, Total Bill, Paid, Date",
      header: "{id:'Reg #', voucher_id:'Voucher', 'sys_user.name'=>'Supplier', l_c:'Supplier Name', bill_no:'Bill/PO No', total_bill:'Total Bill', amount:'Paid', created_at:'Created At'}" },
    { title: "Csv Template for Purchases summary", table_name: "purchases", method_name: "index",
      instruction: "Compact summary export - voucher, supplier, total and paid only.",
      extra_settings: { include_headers: true, encoding: "UTF-8" }.to_json,
      default_content: "Voucher, Supplier, Total Bill, Paid",
      header: "{voucher_id:'Voucher', 'sys_user.name'=>'Supplier', total_bill:'Total Bill', amount:'Paid'}" },

  ]

  # Creation logic
  csv_templates.each do |template|
    CsvTemplate.find_or_create_by!(title: template[:title], table_name: template[:table_name], method_name: template[:method_name]) do |record|
      record.header = template[:header] if template[:header]
      record.instruction = template[:instruction] if template[:instruction]
      record.extra_settings = template[:extra_settings] if template[:extra_settings]
      record.default_content = template[:default_content] if template[:default_content]
    end
  end

end