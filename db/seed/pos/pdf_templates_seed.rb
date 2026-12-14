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
      title: "Contract Types pdf for index",
      table_name: "contract_types",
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
      <div style="font-size:17px; color:#111827; font-weight:600; letter-spacing:0.2px;">Contract Types List</div>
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
                <th class="text-center">Description</th>
                <th class="text-center">Position</th>
              </tr>
            </thead>
            <tbody>
              <% data.each_with_index do |it, index| %>
                <tr>
                  <td class="text-center" width="80"><%= it['id'] %></td>
                  <td class="text-center" width="100"><%= it['code'] %></td>
                  <td class="text-center"><%= it['name'] %></td>
                  <td class="text-center"><%= it['description'] %></td>
                  <td class="text-center" width="80"><%= it['position'] %></td>
                </tr>
              <% end %>
            </tbody>
          </table>

      HTML
    },
    {
      title: "Contract Types pdf for show",
      table_name: "contract_types",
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
      <div style="font-size:17px; color:#111827; font-weight:600; letter-spacing:0.2px;">Contract Types List</div>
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
                <th class="text-center">Description</th>
                <th class="text-center">Position</th>
              </tr>
            </thead>
            <tbody>
              <% data.each_with_index do |it, index| %>
                <tr>
                  <td class="text-center" width="80"><%= it['id'] %></td>
                  <td class="text-center" width="100"><%= it['code'] %></td>
                  <td class="text-center"><%= it['name'] %></td>
                  <td class="text-center"><%= it['description'] %></td>
                  <td class="text-center" width="80"><%= it['position'] %></td>
                </tr>
              <% end %>
            </tbody>
          </table>

      HTML
    },
    {
      title: "Contracts pdf for index",
      table_name: "contracts",
      method_name: "index",
      extra_settings: {
        header: true,
        footer: true,
        page_size: "A4",
        orientation: "Landscape"
      }.to_json,
      content: <<~HTML
        <% @time = Time.zone.now %>
        <table style="width:100%; border-collapse:collapse; margin:4px 0 18px 0; border-bottom:1px solid #E5E7EB;">
  <tr>
    <td style="width:34%; vertical-align:middle; padding:10px 12px 12px 10px;"></td>
    <td style="width:32%; vertical-align:middle; text-align:center; padding:10px 8px;">
      <div style="font-size:17px; color:#111827; font-weight:600; letter-spacing:0.2px;">Contracts List</div>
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
                <th class="text-center">Type #</th>
                <th class="text-center">Title</th>
                <th class="text-center">Reference</th>
                <th class="text-center">Status</th>
                <th class="text-center">Effective</th>
                <th class="text-center">Expires</th>
                <th class="text-center">Party A</th>
                <th class="text-center">Party B</th>
                <th class="text-center">Notes</th>
                <th class="text-center">Created</th>
              </tr>
            </thead>
            <tbody>
              <% data.each do |it| %>
                <tr>
                  <td class="text-center" width="60"><%= it['id'] %></td>
                  <td class="text-center" width="70"><%= it['contract_type_id'] %></td>
                  <td class="text-left"><%= it['title'] %></td>
                  <td class="text-center" width="90"><%= it['reference_code'] %></td>
                  <td class="text-center" width="80"><%= it['status'] %></td>
                  <td class="text-center" width="85"><%= it['effective_on'] %></td>
                  <td class="text-center" width="85"><%= it['expires_on'] %></td>
                  <td class="text-left" width="120"><%= it['party_a_caption'].presence || [it['contractable_type'], it['contractable_id']].compact.join(' #') %></td>
                  <td class="text-left" width="120"><%= it['party_b_caption'].presence || [it['party_b_type'], it['party_b_id']].compact.join(' #') %></td>
                  <td class="text-left"><%= it['notes'].to_s.truncate(80) %></td>
                  <td class="text-center" width="100"><%= it['created_at'] %></td>
                </tr>
              <% end %>
            </tbody>
          </table>

      HTML
    },
    {
      title: "Contracts pdf for show",
      table_name: "contracts",
      method_name: "show",
      extra_settings: {
        header: true,
        footer: true,
        page_size: "A4",
        orientation: "Landscape"
      }.to_json,
      content: <<~HTML
        <% @time = Time.zone.now %>
        <table style="width:100%; border-collapse:collapse; margin:4px 0 18px 0; border-bottom:1px solid #E5E7EB;">
  <tr>
    <td style="width:34%; vertical-align:middle; padding:10px 12px 12px 10px;"></td>
    <td style="width:32%; vertical-align:middle; text-align:center; padding:10px 8px;">
      <div style="font-size:17px; color:#111827; font-weight:600; letter-spacing:0.2px;">Contract</div>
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
                <th class="text-center">Type #</th>
                <th class="text-center">Title</th>
                <th class="text-center">Reference</th>
                <th class="text-center">Status</th>
                <th class="text-center">Effective</th>
                <th class="text-center">Expires</th>
                <th class="text-center">Party A</th>
                <th class="text-center">Party B</th>
                <th class="text-center">Notes</th>
                <th class="text-center">Created</th>
              </tr>
            </thead>
            <tbody>
              <% data.each do |it| %>
                <tr>
                  <td class="text-center" width="60"><%= it['id'] %></td>
                  <td class="text-center" width="70"><%= it['contract_type_id'] %></td>
                  <td class="text-left"><%= it['title'] %></td>
                  <td class="text-center" width="90"><%= it['reference_code'] %></td>
                  <td class="text-center" width="80"><%= it['status'] %></td>
                  <td class="text-center" width="85"><%= it['effective_on'] %></td>
                  <td class="text-center" width="85"><%= it['expires_on'] %></td>
                  <td class="text-left" width="120"><%= it['party_a_caption'].presence || [it['contractable_type'], it['contractable_id']].compact.join(' #') %></td>
                  <td class="text-left" width="120"><%= it['party_b_caption'].presence || [it['party_b_type'], it['party_b_id']].compact.join(' #') %></td>
                  <td class="text-left"><%= it['notes'].to_s.truncate(80) %></td>
                  <td class="text-center" width="100"><%= it['created_at'] %></td>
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
      title: "Ledger Books Pdf for index",
      table_name: "ledger_books",
      method_name: "index",
      extra_settings: {
        header: true,
        footer: true,
        page_size: "A4",
        orientation: "Portrait"
      }.to_json,
      content: <<~HTML
        <% @time = Time.zone.now %>
        <%# The voucher code (POS settings -> Voucher Codes), when these entries have one. %>
        <% show_code = data.any? { |it| it['code'].present? } %>
        <table style="width:100%; border-collapse:collapse; margin:4px 0 18px 0; border-bottom:1px solid #E5E7EB;">
          <tr>
            <td style="width:34%; vertical-align:middle; padding:10px 12px 12px 10px;"></td>
            <td style="width:32%; vertical-align:middle; text-align:center; padding:10px 8px;">
              <div style="font-size:17px; color:#111827; font-weight:600; letter-spacing:0.2px;">User Ledger Book</div>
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
                <th class="text-center">Date</th>
                <th class="text-center">User</th>
                <th class="text-center">Debit</th>
                <th class="text-center">Credit</th>
                <th class="text-center">Balance</th>
                <th class="text-center">Voucher</th>
                <th class="text-center" style="width:30%;">Comment</th>
              </tr>
            </thead>
            <tbody>
              <% fmt = lambda do |n|
                   v = n.to_f.round(2)
                   number_with_delimiter(v == v.to_i ? v.to_i : v)
                 end
                 batha = @pos_setting&.sys_type == 'batha'
              %>
              <% data.each do |it| %>
                <% posted = ''
                   if it['created_at'].present?
                     dt = it['created_at']
                     t = dt.is_a?(String) ? Time.zone.parse(dt) : dt
                     posted = t.respond_to?(:strftime) ? t.strftime('%d-%b-%y') : dt.to_s
                   end
                   bal = it['balance'].to_f
                   voucher_txt = if bal > 0
                     'Jama / Payable'
                   elsif bal < 0
                     'Benam / Receivable'
                   else
                     'Nil'
                   end
                %>
                <tr>
                  <td class="text-center"><%= it['id'] %></td>
                  <% if show_code %><td class="text-center" style="white-space:nowrap;"><%= it['code'].presence || '—' %></td><% end %>
                  <td class="text-center"><%= posted %></td>
                  <td class="text-center"><%= it.dig('sys_user', 'name').presence || it['sys_user_id'] %></td>
                  <td class="text-center"><%= it['debit'] %></td>
                  <td class="text-center"><%= it['credit'] %></td>
                  <td class="text-center"><%= it['balance'] %></td>
                  <td class="text-center" style="font-size:9px;"><strong><%= voucher_txt %></strong></td>
                  <td class="text-left" style="word-wrap: break-word; font-size: 9px; line-height:1.5;">
                    <% details = it['pdf_details'] || {} %>
                    <% if details['source'].present? %><strong><%= details['source'] %></strong><% end %>
                    <%= it['comment'] %>
                    <% Array(details['lines']).each do |line| %>
                      <% rate = line['rate'].to_f
                         rate *= 1000 if batha && details['kind'] == 'voucher' && details['sale'] %>
                      <div style="margin-top:2px;">
                        <strong><%= line['name'] %></strong>
                        <span style="color:#6B7280;">Qty:</span> <%= fmt.call(line['qty']) %>
                        <span style="color:#6B7280;">Rate:</span> <%= fmt.call(rate) %>
                        <span style="color:#6B7280;">Total:</span> <%= fmt.call(line['total']) %>
                      </div>
                    <% end %>
                    <% if details['kind'] == 'order' && Array(details['lines']).any? %>
                      <div style="margin-top:2px;"><span style="color:#6B7280;">Total:</span> <strong><%= fmt.call(details['total']) %></strong></div>
                    <% end %>
                    <% if details['kind'] == 'voucher' && Array(details['lines']).any? %>
                      <div style="margin-top:2px;"><span style="color:#6B7280;">Carriage/Loading:</span> <%= fmt.call(details['carriage_loading']) %></div>
                    <% end %>
                    <% unless details['gst'].nil? %>
                      <div style="margin-top:2px;"><span style="color:#6B7280;">GST:</span> <%= fmt.call(details['gst']) %></div>
                    <% end %>
                    <% if details['po_no'].present? %>
                      <div style="margin-top:2px;"><span style="color:#6B7280;">PO#:</span> <%= details['po_no'] %></div>
                    <% end %>
                    <% if it.dig('account', 'title').present? %>
                      <div style="margin-top:2px;"><span style="color:#6B7280;">Cashier:</span> <strong><%= it.dig('account', 'title') %></strong></div>
                    <% end %>
                  </td>
                </tr>
              <% end %>
              <%# The exported rows' totals, as the list's footer and the v1
                  ledger PDF give them: balance is credit - debit. %>
              <% total_debit  = data.sum { |it| it['debit'].to_f }
                 total_credit = data.sum { |it| it['credit'].to_f }
                 total_net    = total_credit - total_debit
              %>
              <tr style="background:#F3F4F6; font-weight:700;">
                <td class="text-center" colspan="<%= show_code ? 4 : 3 %>" style="border-top:2px solid #374151;">Total</td>
                <td class="text-center" style="border-top:2px solid #374151;"><%= fmt.call(total_debit) %></td>
                <td class="text-center" style="border-top:2px solid #374151;"><%= fmt.call(total_credit) %></td>
                <td class="text-center" style="border-top:2px solid #374151;"><%= fmt.call(total_net) %></td>
                <td class="text-center" style="font-size:9px; border-top:2px solid #374151;">
                  <%= total_net > 0 ? 'Jama / Payable' : (total_net < 0 ? 'Benam / Receivable' : 'Nil') %>
                </td>
                <td class="text-left" style="font-size:9px; border-top:2px solid #374151;">
                  <%= fmt.call(total_credit) %> - <%= fmt.call(total_debit) %>
                </td>
              </tr>
            </tbody>
          </table>
        </div>

      HTML

    },

    {
      title: "Ledger Books Pdf for index (Opening Balance)",
      table_name: "ledger_books",
      method_name: "index",
      extra_settings: {
        header: false,
        footer: false,
        page_size: "A4",
        orientation: "Portrait"
      }.to_json,
      content: <<~HTML
        <%# Laid out as ledger_books/_ledger_book_ob (and payments 1-ASC OP): oldest
            first, Opening/Current balance when one party, item lines in Remarks. %>
        <%
          rows = data.sort_by { |it| [Time.zone.parse(it['created_at'].to_s).to_i, it['id'].to_i] }
          party_ids = rows.map { |it| it['sys_user_id'] }.compact.uniq
          single_party = party_ids.size == 1
          fmt = ->(value) { v = value.to_f.round(2); number_with_delimiter(v == v.to_i ? v.to_i : v) }
          if single_party && rows.any?
            opening_balance = rows.first['balance'].to_f - (rows.first['credit'].to_f - rows.first['debit'].to_f)
            current_balance = rows.last['balance'].to_f
          end
          dates = rows.filter_map { |it| Time.zone.parse(it['created_at'].to_s)&.to_date if it['created_at'].present? }
          from = (extras['from'].presence && Time.zone.parse(extras['from'].to_s)&.to_date) || dates.min
          to = (extras['to'].presence && Time.zone.parse(extras['to'].to_s)&.to_date) || dates.max
          total_debit = rows.sum { |it| it['debit'].to_f }
          total_credit = rows.sum { |it| it['credit'].to_f }
          company = @pos_setting&.brand_name
          show_code = rows.any? { |it| it['code'].present? }
          batha = @pos_setting&.sys_type == 'batha'
        %>
        <style>
          .ob-table { width: 100%; border-collapse: collapse; font-size: 12px; }
          .ob-table th, .ob-table td { border: 1px solid #111827; padding: 6px 7px; vertical-align: top; }
          .ob-table th { background: #F3F4F6; font-weight: 700; }
          .ob-num { text-align: right; white-space: nowrap; vertical-align: middle; }
          .ob-remark p, .ob-remark div { margin: 2px 0; }
          .ob-strong { font-weight: 700; }
        </style>

        <% if company.present? %>
          <h2 style="text-align: center; margin: 0 0 14px 0; font-size: 20px;"><%= company %></h2>
        <% end %>
        <table style="width: 100%; margin-bottom: 14px;">
          <tr>
            <td style="vertical-align: top;">
              <h1 style="font-size: 20px; margin: 0;"><%= single_party ? 'Ledger Book by Opening Balance' : 'User Ledger List' %></h1>
            </td>
            <td style="vertical-align: top; text-align: right; font-size: 13px; font-weight: 700; line-height: 1.8;">
              <% if single_party %>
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
              <% details = it['pdf_details'] || {} %>
              <% account_label = it.dig('account', 'title').presence || it.dig('sys_user', 'name') %>
              <tr>
                <td><%= Time.zone.parse(it['created_at'].to_s).strftime('%d/%m/%Y') if it['created_at'].present? %></td>
                <% if show_code %><td style="white-space: nowrap;"><%= it['code'].presence || '—' %></td><% end %>
                <td><%= account_label %></td>
                <td class="ob-remark">
                  <% if details['source'].present? %><p class="ob-strong"><%= details['source'] %></p><% end %>
                  <% if it['comment'].present? %><p><%= it['comment'] %></p><% end %>
                  <% Array(details['lines']).each do |line| %>
                    <% rate = line['rate'].to_f
                       rate *= 1000 if batha && details['kind'] == 'voucher' && details['sale'] %>
                    <p class="ob-strong">
                      <%= line['name'] %>
                      Qty: <%= fmt.(line['qty']) %>
                      Rate: <%= fmt.(rate) %>
                      Total: <%= fmt.(line['total']) %>
                    </p>
                  <% end %>
                  <% if details['kind'] == 'order' && Array(details['lines']).any? %>
                    <p class="ob-strong">Total: <%= fmt.(details['total']) %></p>
                  <% end %>
                  <% if details['kind'] == 'voucher' && Array(details['lines']).any? %>
                    <p>Carriage/Loading: <%= fmt.(details['carriage_loading']) %></p>
                  <% end %>
                  <% unless details['gst'].nil? %>
                    <p>GST: <%= fmt.(details['gst']) %></p>
                  <% end %>
                  <% if details['po_no'].present? %>
                    <p>PO#: <%= details['po_no'] %></p>
                  <% end %>
                </td>
                <td class="ob-num"><%= fmt.(it['debit']) %></td>
                <td class="ob-num"><%= fmt.(it['credit']) %></td>
                <td class="ob-num"><%= fmt.(it['balance']) %></td>
              </tr>
            <% end %>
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
      title: "Ledger Books Pdf for show",
      table_name: "ledger_books",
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
              <div style="font-size:17px; color:#111827; font-weight:600; letter-spacing:0.2px;">Ledger Book</div>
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
                <th class="text-center">Date</th>
                <th class="text-center">User</th>
                <th class="text-center">Debit</th>
                <th class="text-center">Credit</th>
                <th class="text-center">Balance</th>
                <th class="text-center">Voucher / Ref</th>
                <th class="text-center">Comment</th>
              </tr>
            </thead>
            <tbody>
              <% data.each do |it| %>
                <% posted = ''
                   if it['created_at'].present?
                     dt = it['created_at']
                     t = dt.is_a?(String) ? Time.zone.parse(dt) : dt
                     posted = t.respond_to?(:strftime) ? t.strftime('%d-%b-%y') : dt.to_s
                   end
                   bal = it['balance'].to_f
                   voucher_txt = if bal > 0
                     'Jama / Payable'
                   elsif bal < 0
                     'Benam / Receivable'
                   else
                     'Nil'
                   end
                %>
                <tr>
                  <td class="text-center"><%= it['id'] %></td>
                  <td class="text-center"><%= it['code'].presence || '—' %></td>
                  <td class="text-center"><%= posted %></td>
                  <td class="text-center"><%= it.dig('sys_user', 'name').presence || it['sys_user_id'] %></td>
                  <td class="text-center"><%= it['debit'] %></td>
                  <td class="text-center"><%= it['credit'] %></td>
                  <td class="text-center"><%= it['balance'] %></td>
                  <td style="text-align:left; font-size:9px; line-height:1.5;">
                    <span style="color:#6B7280;">Voucher:</span> <strong><%= voucher_txt %></strong>
                    <% if it['purchase_sale_detail_id'].present? %>
                      <br><span style="color:#6B7280;">PSD:</span> <strong><%= it['purchase_sale_detail_id'] %></strong>
                    <% end %>
                    <% if it['order_id'].present? %>
                      <br><span style="color:#6B7280;">Order:</span> <strong><%= it['order_id'] %></strong>
                    <% end %>
                    <% if it['purchase_sale_detail_id'].blank? && it['order_id'].blank? %>
                      <br><span style="color:#6B7280;">Ref:</span> —
                    <% end %>
                  </td>
                  <td class="text-left" style="max-width: 200px; word-wrap: break-word; font-size: 9px;">
                    <%= it['comment'] %>
                    <% if it.dig('account', 'title').present? %>
                      <div style="margin-top:2px;"><%= it.dig('account', 'title') %></div>
                    <% end %>
                  </td>
                </tr>
              <% end %>
            </tbody>
          </table>

      HTML

    },
    {
      title: "Staff Ledger Books Pdf for index",
      table_name: "staff_ledger_books",
      method_name: "index",
      extra_settings: {
        header: true,
        footer: true,
        page_size: "A4",
        orientation: "Portrait"
      }.to_json,
      content: <<~HTML
        <% @time = Time.zone.now %>
        <%# The voucher code (POS settings -> Voucher Codes), when these entries have one. %>
        <% show_code = data.any? { |it| it['code'].present? } %>
        <table style="width:100%; border-collapse:collapse; margin:4px 0 18px 0; border-bottom:1px solid #E5E7EB;">
          <tr>
            <td style="width:34%; vertical-align:middle; padding:10px 12px 12px 10px;"></td>
            <td style="width:32%; vertical-align:middle; text-align:center; padding:10px 8px;">
              <div style="font-size:17px; color:#111827; font-weight:600; letter-spacing:0.2px;">Staff Ledger Books List</div>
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
                <th class="text-center">Date</th>
                <th class="text-center">Staff</th>
                <th class="text-center">Debit</th>
                <th class="text-center">Credit</th>
                <th class="text-center">Balance</th>
                <th class="text-center">Voucher / Ref</th>
                <th class="text-center">Comment</th>
              </tr>
            </thead>
            <tbody>
              <% data.each do |it| %>
                <% posted = ''
                   if it['created_at'].present?
                     dt = it['created_at']
                     t = dt.is_a?(String) ? Time.zone.parse(dt) : dt
                     posted = t.respond_to?(:strftime) ? t.strftime('%d-%b-%y') : dt.to_s
                   end
                   bal = it['balance'].to_f
                   voucher_txt = if bal > 0
                     'Jama / Payable'
                   elsif bal < 0
                     'Benam / Receivable'
                   else
                     'Nil'
                   end
                %>
                <tr>
                  <td class="text-center"><%= it['id'] %></td>
                  <% if show_code %><td class="text-center" style="white-space:nowrap;"><%= it['code'].presence || '—' %></td><% end %>
                  <td class="text-center"><%= posted %></td>
                  <td class="text-center"><%= it.dig('staff', 'name').presence || it['staff_id'] %></td>
                  <td class="text-center"><%= it['debit'] %></td>
                  <td class="text-center"><%= it['credit'] %></td>
                  <td class="text-center"><%= it['balance'] %></td>
                  <td style="text-align:left; font-size:9px; line-height:1.5;">
                    <span style="color:#6B7280;">Voucher:</span> <strong><%= voucher_txt %></strong>
                    <% if it['salary_detail_id'].present? %>
                      <br><span style="color:#6B7280;">Salary Det:</span> <strong><%= it['salary_detail_id'] %></strong>
                    <% end %>
                    <% if it['salary_id'].present? %>
                      <br><span style="color:#6B7280;">Salary:</span> <strong><%= it['salary_id'] %></strong>
                    <% end %>
                    <% if it['salary_detail_id'].blank? && it['salary_id'].blank? %>
                      <br><span style="color:#6B7280;">Ref:</span> —
                    <% end %>
                  </td>
                  <td class="text-left" style="max-width: 200px; word-wrap: break-word; font-size: 9px;">
                    <%# An entry booked from a salary or salary detail keeps its comment
                        and cashier account there, not on the ledger row. %>
                    <% [it['comment'], it.dig('salary', 'comment'), it.dig('salary_detail', 'comment')].map { |c| c.to_s.strip }.reject(&:empty?).uniq.each do |note| %>
                      <div><%= note %></div>
                    <% end %>
                    <% if it.dig('account', 'title').present? %>
                      <div style="margin-top:2px;"><%= it.dig('account', 'title') %></div>
                    <% elsif it.dig('salary', 'account', 'title').present? %>
                      <div style="margin-top:2px;"><span style="color:#6B7280;">Cashier:</span> <%= it.dig('salary', 'account', 'title') %></div>
                    <% end %>
                  </td>
                </tr>
              <% end %>
            </tbody>
          </table>

      HTML

    },
    {
      title: "Staff Ledger Books Pdf for index (Opening Balance)",
      table_name: "staff_ledger_books",
      method_name: "index",
      extra_settings: {
        header: false,
        footer: false,
        page_size: "A4",
        orientation: "Portrait"
      }.to_json,
      content: <<~HTML
        <%# staff_ledger_books/_staff_ledger_book_ob — oldest first, balances when one staff. %>
        <%
          rows = data.sort_by { |it| [Time.zone.parse(it['created_at'].to_s).to_i, it['id'].to_i] }
          staff_ids = rows.map { |it| it['staff_id'] }.compact.uniq
          single_staff = staff_ids.size == 1
          fmt = ->(value) { v = value.to_f.round(2); number_with_delimiter(v == v.to_i ? v.to_i : v) }
          if single_staff && rows.any?
            opening_balance = rows.first['balance'].to_f - (rows.first['credit'].to_f - rows.first['debit'].to_f)
            current_balance = rows.last['balance'].to_f
          end
          dates = rows.filter_map { |it| Time.zone.parse(it['created_at'].to_s)&.to_date if it['created_at'].present? }
          from = (extras['from'].presence && Time.zone.parse(extras['from'].to_s)&.to_date) || dates.min
          to = (extras['to'].presence && Time.zone.parse(extras['to'].to_s)&.to_date) || dates.max
          total_debit = rows.sum { |it| it['debit'].to_f }
          total_credit = rows.sum { |it| it['credit'].to_f }
          company = @pos_setting&.brand_name
          show_code = rows.any? { |it| it['code'].present? }
        %>
        <style>
          .ob-table { width: 100%; border-collapse: collapse; font-size: 12px; }
          .ob-table th, .ob-table td { border: 1px solid #111827; padding: 6px 7px; vertical-align: top; }
          .ob-table th { background: #F3F4F6; font-weight: 700; }
          .ob-num { text-align: right; white-space: nowrap; vertical-align: middle; }
          .ob-remark p { margin: 2px 0; }
          .ob-strong { font-weight: 700; }
        </style>

        <% if company.present? %>
          <h2 style="text-align: center; margin: 0 0 14px 0; font-size: 20px;"><%= company %></h2>
        <% end %>
        <table style="width: 100%; margin-bottom: 14px;">
          <tr>
            <td style="vertical-align: top;">
              <h1 style="font-size: 20px; margin: 0;"><%= single_staff ? 'Staff Ledger Book by Opening Balance' : 'Staff Ledger List' %></h1>
            </td>
            <td style="vertical-align: top; text-align: right; font-size: 13px; font-weight: 700; line-height: 1.8;">
              <% if single_staff %>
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
              <th style="text-align: left;" width="95">Staff</th>
              <th style="text-align: left;">Remarks</th>
              <th class="ob-num" width="75">Debit</th>
              <th class="ob-num" width="75">Credit</th>
              <th class="ob-num" width="80">Balance</th>
            </tr>
          </thead>
          <tbody>
            <% rows.each do |it| %>
              <% staff_label = it.dig('staff', 'name').presence || it['staff_id'] %>
              <% notes = [it['comment'], it.dig('salary', 'comment'), it.dig('salary_detail', 'comment')].map { |c| c.to_s.strip }.reject(&:empty?).uniq %>
              <% account_label = it.dig('account', 'title').presence || it.dig('salary', 'account', 'title') %>
              <tr>
                <td><%= Time.zone.parse(it['created_at'].to_s).strftime('%d/%m/%Y') if it['created_at'].present? %></td>
                <% if show_code %><td style="white-space: nowrap;"><%= it['code'].presence || '—' %></td><% end %>
                <td><%= staff_label %></td>
                <td class="ob-remark">
                  <% notes.each do |note| %><p><%= note %></p><% end %>
                  <% if account_label.present? %><p class="ob-strong"><%= account_label %></p><% end %>
                  <% if it['salary_id'].present? %><p>Salary #<%= it['salary_id'] %></p><% end %>
                  <% if it['salary_detail_id'].present? %><p>Salary detail #<%= it['salary_detail_id'] %></p><% end %>
                </td>
                <td class="ob-num"><%= fmt.(it['debit']) %></td>
                <td class="ob-num"><%= fmt.(it['credit']) %></td>
                <td class="ob-num"><%= fmt.(it['balance']) %></td>
              </tr>
            <% end %>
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
      title: "Staff Ledger Books Pdf for show",
      table_name: "staff_ledger_books",
      method_name: "show",
      extra_settings: {
        header: true,
        footer: true,
        page_size: "A4",
        orientation: "Portrait"
      }.to_json,
      content: <<~HTML
        <% @time = Time.zone.now %>
        <%# The voucher code (POS settings -> Voucher Codes), when the entry has one. %>
        <% show_code = data.any? { |it| it['code'].present? } %>
        <table style="width:100%; border-collapse:collapse; margin:4px 0 18px 0; border-bottom:1px solid #E5E7EB;">
          <tr>
            <td style="width:34%; vertical-align:middle; padding:10px 12px 12px 10px;"></td>
            <td style="width:32%; vertical-align:middle; text-align:center; padding:10px 8px;">
              <div style="font-size:17px; color:#111827; font-weight:600; letter-spacing:0.2px;">Staff Ledger Book</div>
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
                <th class="text-center">Date</th>
                <th class="text-center">Staff</th>
                <th class="text-center">Debit</th>
                <th class="text-center">Credit</th>
                <th class="text-center">Balance</th>
                <th class="text-center">Voucher / Ref</th>
                <th class="text-center">Comment</th>
              </tr>
            </thead>
            <tbody>
              <% data.each do |it| %>
                <% posted = ''
                   if it['created_at'].present?
                     dt = it['created_at']
                     t = dt.is_a?(String) ? Time.zone.parse(dt) : dt
                     posted = t.respond_to?(:strftime) ? t.strftime('%d-%b-%y') : dt.to_s
                   end
                   bal = it['balance'].to_f
                   voucher_txt = if bal > 0
                     'Jama / Payable'
                   elsif bal < 0
                     'Benam / Receivable'
                   else
                     'Nil'
                   end
                %>
                <tr>
                  <td class="text-center"><%= it['id'] %></td>
                  <% if show_code %><td class="text-center" style="white-space:nowrap;"><%= it['code'].presence || '—' %></td><% end %>
                  <td class="text-center"><%= posted %></td>
                  <td class="text-center"><%= it.dig('staff', 'name').presence || it['staff_id'] %></td>
                  <td class="text-center"><%= it['debit'] %></td>
                  <td class="text-center"><%= it['credit'] %></td>
                  <td class="text-center"><%= it['balance'] %></td>
                  <td style="text-align:left; font-size:9px; line-height:1.5;">
                    <span style="color:#6B7280;">Voucher:</span> <strong><%= voucher_txt %></strong>
                    <% if it['salary_detail_id'].present? %>
                      <br><span style="color:#6B7280;">Salary Det:</span> <strong><%= it['salary_detail_id'] %></strong>
                    <% end %>
                    <% if it['salary_id'].present? %>
                      <br><span style="color:#6B7280;">Salary:</span> <strong><%= it['salary_id'] %></strong>
                    <% end %>
                    <% if it['salary_detail_id'].blank? && it['salary_id'].blank? %>
                      <br><span style="color:#6B7280;">Ref:</span> —
                    <% end %>
                  </td>
                  <td class="text-left" style="max-width: 200px; word-wrap: break-word; font-size: 9px;">
                    <%# An entry booked from a salary or salary detail keeps its comment
                        and cashier account there, not on the ledger row. %>
                    <% [it['comment'], it.dig('salary', 'comment'), it.dig('salary_detail', 'comment')].map { |c| c.to_s.strip }.reject(&:empty?).uniq.each do |note| %>
                      <div><%= note %></div>
                    <% end %>
                    <% if it.dig('account', 'title').present? %>
                      <div style="margin-top:2px;"><%= it.dig('account', 'title') %></div>
                    <% elsif it.dig('salary', 'account', 'title').present? %>
                      <div style="margin-top:2px;"><span style="color:#6B7280;">Cashier:</span> <%= it.dig('salary', 'account', 'title') %></div>
                    <% end %>
                  </td>
                </tr>
              <% end %>
            </tbody>
          </table>

      HTML

    },

    # ---------------- Stock Transfers (/stock_transfers) ----------------
    # StockTransfersController#download_transfers_pdf hands them the transfers
    # as JSON: from_title, to_title, created_by_name and stock_transfer_items
    # (stockable_title, stockable_kind, serial_titles, serials_label); extras:
    # 'period' (the search's dates), 'ticked' (an export of ticked rows),
    # 'codes' (voucher codes in use). Drawn on the invoice styles. Quoted
    # heredocs ('HTML'): the ERB's #{} is not the seed's. Also added on deploy
    # by db/migrate/20261127110000_add_stock_transfer_templates.rb where a
    # tenant has none.
    # The list's Download report has a row per template here bar 'show',
    # labelled by its title (StockTransfersController#load_report_templates),
    # so those titles read as menu rows.
    {
      title: "Stock transfers — Summary",
      table_name: "stock_transfers",
      method_name: "index",
      extra_settings: {
        header: true,
        footer: true,
        page_size: "A4",
        orientation: "Portrait"
      }.to_json,
      content: <<~'HTML'
        <%# Download report, Summary: one row per transfer, then each route's totals.
            On the page, sizes and rules of the transfer's own print ('show', the
            Export PDF): its side padding, invoice-size cells, a gray rule between
            rows -- not the other lists' tight .inv-list. %>
        <% qty    = ->(v) { number_with_precision(v.to_f, precision: 2, delimiter: ',', strip_insignificant_zeros: true) } %>
        <% extras = extras || {} %>
        <% codes  = extras['codes'] || data.any? { |it| it['code'].present? } %>
        <% edge   = [@pos_setting&.pdf_margin_left.to_f, @pos_setting&.pdf_margin_right.to_f].max < 4 %>
        <% rows = data.map do |it|
             lines = Array(it['stock_transfer_items'])
             { it: it, lines: lines, quantity: lines.sum { |line| line['quantity'].to_f } }
           end %>
        <% routes = rows.group_by { |row| [row[:it]['from_title'], row[:it]['to_title']].join(' → ') }
                       .map { |route, list| [route, list.size, list.sum { |row| row[:quantity] }] }
                       .sort_by(&:first) %>
        <%= render partial: "v2/zerobase/purchases/partials/invoice_styles", formats: [:pdf] %>

        <div class="inv<%= ' inv-padded' if edge %>">
          <%= render partial: "v2/zerobase/purchases/partials/report_head", formats: [:pdf],
                     locals: { title: "Stock Transfers", label: extras['ticked'] ? 'Ticked rows' : 'Period',
                               main: pluralize(rows.size, 'transfer'), sub: report_period(*Array(extras['period'])) } %>

          <table class="inv-items inv-items-ruled">
            <tr>
              <th style="width: 5%;">#</th>
              <% if codes %><th style="width: 9%;">Code</th><% end %>
              <th style="width: 12%;">Date</th>
              <th style="width: 15%;">From → To</th>
              <th>Products / items</th>
              <th class="num" style="width: 7%;">Qty</th>
              <th style="width: 11%;">By</th>
              <th style="width: 13%;">Comment</th>
            </tr>
            <% if rows.empty? %>
              <tr><td colspan="<%= codes ? 8 : 7 %>" class="inv-empty">No transfers match this export.</td></tr>
            <% end %>
            <% rows.each do |row| %>
              <% it = row[:it] %>
              <% posted = it['created_at'].present? ? (Time.zone.parse(it['created_at'].to_s) rescue nil) : nil %>
              <tr>
                <td><span class="inv-item"><%= it['id'] %></span></td>
                <% if codes %><td><%= it['code'].presence || '—' %></td><% end %>
                <td>
                  <% if posted %><%= posted.strftime('%d %b %Y') %><div class="inv-serial"><%= posted.strftime('%I:%M %p') %></div><% end %>
                </td>
                <td><%= it['from_title'] %> → <b><%= it['to_title'] %></b></td>
                <td class="inv-wrap">
                  <% row[:lines].each_with_index do |line, index| %><%= ', ' if index.positive? %><span class="inv-item"><%= line['stockable_title'].presence || '—' %></span>&nbsp;×&nbsp;<%= qty.(line['quantity']) %><% end %>
                </td>
                <td class="num"><b><%= qty.(row[:quantity]) %></b></td>
                <td><%= it['created_by_name'].presence || '—' %></td>
                <td class="inv-wrap"><%= it['comment'] %></td>
              </tr>
            <% end %>
            <tr class="sum">
              <td colspan="<%= codes ? 5 : 4 %>"><%= pluralize(rows.size, 'transfer') %>, <%= pluralize(rows.sum { |row| row[:lines].size }, 'line') %></td>
              <td class="num"><b><%= qty.(rows.sum { |row| row[:quantity] }) %></b></td>
              <td colspan="2"></td>
            </tr>
          </table>

          <% if routes.size > 1 %>
            <div class="inv-block-gap">
              <div class="inv-section-title">By route</div>
              <table class="inv-items inv-items-ruled" style="margin-top: 6px;">
                <tr>
                  <th class="idx">#</th>
                  <th>From → To</th>
                  <th class="num" style="width: 14%;">Transfers</th>
                  <th class="num" style="width: 14%;">Qty</th>
                </tr>
                <% routes.each_with_index do |(route, count, quantity), index| %>
                  <tr>
                    <td class="idx"><%= index + 1 %></td>
                    <td><span class="inv-item"><%= route %></span></td>
                    <td class="num"><%= count %></td>
                    <td class="num"><b><%= qty.(quantity) %></b></td>
                  </tr>
                <% end %>
              </table>
            </div>
          <% end %>
        </div>
      HTML
    },
    {
      title: "Stock transfers — Detailed (products moved)",
      table_name: "stock_transfers",
      method_name: "detailed",
      extra_settings: {
        header: true,
        footer: true,
        page_size: "A4",
        orientation: "Portrait"
      }.to_json,
      content: <<~'HTML'
        <%# Download report, Detailed: what the transfers moved, one row per
            product / item with its total quantity -- no block per transfer (the
            Summary lists them). Sizes and rules of the transfer's own print
            ('show'), as the Summary. No page-break-inside on the table: it is the
            whole report, and a long one would be pushed off the first page. %>
        <% qty    = ->(v) { number_with_precision(v.to_f, precision: 2, delimiter: ',', strip_insignificant_zeros: true) } %>
        <% extras = extras || {} %>
        <% edge   = [@pos_setting&.pdf_margin_left.to_f, @pos_setting&.pdf_margin_right.to_f].max < 4 %>
        <% transfers = Array(data) %>
        <% all_lines = transfers.flat_map { |it| Array(it['stock_transfer_items']) } %>
        <% products  = all_lines.group_by { |line| [line['stockable_title'], line['stockable_kind']] }
                                .map { |(name, kind), lines| [name, kind, lines.sum { |line| line['quantity'].to_f }] }
                                .sort_by { |name, _, _| name.to_s } %>
        <%= render partial: "v2/zerobase/purchases/partials/invoice_styles", formats: [:pdf] %>

        <div class="inv<%= ' inv-padded' if edge %>">
          <%= render partial: "v2/zerobase/purchases/partials/report_head", formats: [:pdf],
                     locals: { title: "Stock Transfers — Detailed", label: extras['ticked'] ? 'Ticked rows' : 'Period',
                               main: pluralize(transfers.size, 'transfer'), sub: report_period(*Array(extras['period'])),
                               facts: [['Lines', all_lines.size]] } %>

          <% if products.empty? %>
            <div class="inv-empty">No transfers match this export.</div>
          <% else %>
            <div class="inv-section-title" style="margin-top: 22px;">Products and items moved</div>
            <table class="inv-items inv-items-ruled" style="margin-top: 6px;">
              <tr>
                <th class="idx">#</th>
                <th>Product / item</th>
                <th class="num" style="width: 14%;">Qty</th>
              </tr>
              <% products.each_with_index do |(name, kind, quantity), index| %>
                <tr>
                  <td class="idx"><%= index + 1 %></td>
                  <td>
                    <span class="inv-item"><%= name.presence || '—' %></span>
                    <% if kind == 'Raw item' %><span class="inv-tag">Raw item</span><% end %>
                  </td>
                  <td class="num"><b><%= qty.(quantity) %></b></td>
                </tr>
              <% end %>
              <tr class="sum">
                <td></td>
                <td><%= pluralize(products.size, 'product') %></td>
                <td class="num"><b><%= qty.(products.sum { |row| row[2] }) %></b></td>
              </tr>
            </table>
          <% end %>
        </div>
      HTML
    },
    {
      title: "Stock Transfers PDF for show",
      table_name: "stock_transfers",
      method_name: "show",
      extra_settings: {
        header: true,
        footer: false,
        page_size: "A4",
        orientation: "Portrait"
      }.to_json,
      content: <<~'HTML'
        <%# Each transfer as a printed document, one to a page: the list's Export PDF
            of ticked rows, a row's / the transfer page's Download PDF, and its Print
            page. The branches card (From | To | date, number, code, who made it); the
            lines with their serials under each; the comment beside the total;
            signature lines for who sent and who received the stock. %>
        <% qty     = ->(v) { number_with_precision(v.to_f, precision: 2, delimiter: ',', strip_insignificant_zeros: true) } %>
        <% printed = Time.zone.now %>
        <% edge    = [@pos_setting&.pdf_margin_left.to_f, @pos_setting&.pdf_margin_right.to_f].max < 4 %>
        <%= render partial: "v2/zerobase/purchases/partials/invoice_styles", formats: [:pdf] %>
        <style type="text/css">.inv-page-break { page-break-after: always; height: 0; }</style>

        <% Array(data).each_with_index do |it, doc_index| %>
          <% lines  = Array(it['stock_transfer_items']) %>
          <% total  = lines.sum { |line| line['quantity'].to_f } %>
          <% posted = it['created_at'].present? ? (Time.zone.parse(it['created_at'].to_s) rescue nil) : nil %>
          <% reprint = posted.present? && printed - posted > 10.minutes %>
          <% if doc_index.positive? %><div class="inv-page-break"></div><% end %>
          <div class="inv<%= ' inv-padded' if edge %>">
            <div class="inv-title">
              <div class="inv-title-name">Stock Transfer</div>
            </div>

            <table class="inv-cards">
              <tr>
                <td class="inv-card inv-card-party">
                  <table class="inv-party-row">
                    <tr>
                      <td class="inv-party-label">
                        <div class="inv-label">From</div>
                        <% if it['code'].present? %><div class="inv-code"><%= it['code'] %></div><% end %>
                      </td>
                      <td class="inv-party-main">
                        <div class="inv-party"><%= it['from_title'] %></div>
                        <div class="inv-sub">To <b><%= it['to_title'] %></b></div>
                      </td>
                      <td class="inv-party-when">
                        <table class="inv-kv">
                          <tr><td class="k">Date</td><td class="v"><%= posted&.strftime('%d %b %Y') %></td></tr>
                          <tr><td class="k">Time</td><td class="v"><%= posted&.strftime('%I:%M %p') %></td></tr>
                          <tr><td class="k">Transfer #</td><td class="v"><%= it['id'] %></td></tr>
                          <% if it['created_by_name'].present? %>
                            <tr><td class="k">By</td><td class="v"><%= it['created_by_name'] %></td></tr>
                          <% end %>
                          <tr><td class="k"><%= reprint ? 'Reprinted' : 'Printed' %></td><td class="v"><%= printed.strftime('%d %b %Y, %I:%M %p') %></td></tr>
                        </table>
                      </td>
                    </tr>
                  </table>
                </td>
              </tr>
            </table>

            <table class="inv-items inv-items-fit">
              <tr>
                <th class="idx">#</th>
                <th class="inv-item-col">Item</th>
                <th class="num">Qty</th>
              </tr>
              <% if lines.empty? %>
                <tr><td></td><td class="inv-empty" colspan="2">No lines.</td></tr>
              <% end %>
              <% lines.each_with_index do |line, index| %>
                <% serials = Array(line['serial_titles']) %>
                <tr<%= ' class="has-serials"'.html_safe if serials.any? %>>
                  <td class="idx"><%= index + 1 %></td>
                  <td>
                    <span class="inv-item"><%= line['stockable_title'].presence || '—' %></span>
                    <% if line['stockable_kind'] == 'Raw item' %><span class="inv-tag">Raw item</span><% end %>
                    <% if line['comment'].present? %><div class="inv-serial"><%= line['comment'] %></div><% end %>
                  </td>
                  <td class="num"><b><%= qty.(line['quantity']) %></b></td>
                </tr>
                <% if serials.any? %>
                  <tr class="inv-serial-row">
                    <td></td>
                    <td colspan="2"><div class="inv-serial"><%= line['serials_label'].presence || 'Serials' %>: <%= serials.join(', ') %></div></td>
                  </tr>
                <% end %>
              <% end %>
              <tr class="sum">
                <td></td>
                <td><%= pluralize(lines.size, 'line') %></td>
                <td class="num"><b><%= qty.(total) %></b></td>
              </tr>
            </table>

            <table class="inv-foot">
              <tr>
                <td class="inv-side" style="width: 54%;">
                  <% if it['comment'].present? %>
                    <div class="inv-block">
                      <div class="inv-label">Comment</div>
                      <div class="inv-text"><%= it['comment'] %></div>
                    </div>
                  <% end %>
                </td>
                <td style="width: 46%;">
                  <div class="inv-due"><span class="v"><%= qty.(total) %></span><span class="k">Total quantity moved</span></div>
                </td>
              </tr>
            </table>

            <table class="inv-sign">
              <tr>
                <td><div class="line">Sent by (<%= it['from_title'] %>)</div></td>
                <td class="inv-sign-gap"></td>
                <td><div class="line">Received by (<%= it['to_title'] %>)</div></td>
              </tr>
            </table>
          </div>
        <% end %>
      HTML
    },
  ]

  pdf_templates.each do |attrs|
    record = PdfTemplate.find_or_initialize_by(
      title: attrs[:title],
      table_name: attrs[:table_name],
      method_name: attrs[:method_name]
    )
    record.extra_settings = attrs[:extra_settings]
    record.content = attrs[:content]
    record.save!
  end

end